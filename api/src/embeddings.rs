use anyhow::{Context, Result, bail};
use log::info;
use moka::future::Cache;
use serde::Deserialize;
use std::sync::LazyLock;
use std::time::Duration;

// Must match the model and dimensions used to build the Qdrant collections (DATA/data.yaml)
const DEFAULT_EMBEDDING_MODEL: &str = "gemini-embedding-001";
const DEFAULT_EMBEDDING_DIMENSIONS: u32 = 768;
// Queries are embedded like the stored names (symmetric); this beat RETRIEVAL_QUERY in
// PLAN/embeddingSettingComparison.md
const DEFAULT_QUERY_TASK_TYPE: &str = "RETRIEVAL_DOCUMENT";
// Instruction label prepended to every embedded text, stored names and queries alike
// (embeddings.text_prefix in DATA/data.yaml; see PLAN/embeddingSettingComparison.md)
const DEFAULT_TEXT_PREFIX: &str = "";

// /api/search embeds the same query for both collections (concurrently); cache to call Vertex AI once
static EMBEDDING_CACHE: LazyLock<Cache<String, Vec<f32>>> = LazyLock::new(|| {
    Cache::builder()
        .max_capacity(10_000)
        .time_to_live(Duration::from_secs(24 * 3600))
        .build()
});

#[derive(Deserialize)]
struct EmbeddingValues {
    values: Vec<f32>,
}

#[derive(Deserialize)]
struct Prediction {
    embeddings: EmbeddingValues,
}

#[derive(Deserialize)]
struct PredictResponse {
    predictions: Vec<Prediction>,
}

pub async fn fetch_embeddings(input: &str) -> Result<Vec<f32>> {
    // try_get_with: concurrent requests for the same text share one Vertex AI call
    EMBEDDING_CACHE
        .try_get_with(input.to_string(), fetch_embeddings_uncached(input))
        .await
        .map_err(|e| anyhow::anyhow!("{e:#}"))
}

async fn fetch_embeddings_uncached(input: &str) -> Result<Vec<f32>> {
    info!("Fetching embedding from Vertex AI for {:?}", input);

    let project = std::env::var("GOOGLE_CLOUD_PROJECT")
        .context("GOOGLE_CLOUD_PROJECT not set")?;
    let location = std::env::var("GOOGLE_CLOUD_LOCATION")
        .unwrap_or_else(|_| "europe-west1".to_string());

    let provider = gcp_auth::provider().await
        .context("Failed to initialize GCP auth")?;
    let token = provider
        .token(&["https://www.googleapis.com/auth/cloud-platform"])
        .await
        .context("Failed to get GCP access token")?;

    let model = std::env::var("EMBEDDING_MODEL")
        .unwrap_or_else(|_| DEFAULT_EMBEDDING_MODEL.to_string());
    let task_type = std::env::var("EMBEDDING_QUERY_TASK_TYPE")
        .unwrap_or_else(|_| DEFAULT_QUERY_TASK_TYPE.to_string());
    let prefix = std::env::var("EMBEDDING_TEXT_PREFIX")
        .unwrap_or_else(|_| DEFAULT_TEXT_PREFIX.to_string());
    let dimensions = std::env::var("EMBEDDING_DIMENSIONS")
        .ok()
        .and_then(|d| d.parse::<u32>().ok())
        .unwrap_or(DEFAULT_EMBEDDING_DIMENSIONS);

    let url = format!(
        "https://{location}-aiplatform.googleapis.com/v1/projects/{project}/locations/{location}/publishers/google/models/{model}:predict"
    );

    let body = serde_json::json!({
        "instances": [{"content": format!("{prefix}{input}"), "task_type": task_type}],
        "parameters": {"outputDimensionality": dimensions}
    });

    let client = reqwest::Client::new();
    let response = client
        .post(&url)
        .bearer_auth(token.as_str())
        .json(&body)
        .send()
        .await
        .context("HTTP request to Vertex AI failed")?;

    if !response.status().is_success() {
        let status = response.status();
        let text = response.text().await.unwrap_or_default();
        bail!("Vertex AI returned {}: {}", status, text);
    }

    let parsed: PredictResponse = response
        .json()
        .await
        .context("Failed to parse Vertex AI response")?;

    parsed
        .predictions
        .into_iter()
        .next()
        .map(|p| p.embeddings.values)
        .context("Vertex AI returned no predictions")
}
