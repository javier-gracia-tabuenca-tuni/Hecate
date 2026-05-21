use anyhow::{Context, Result, bail};
use log::info;
use serde::Deserialize;

const EMBEDDING_MODEL: &str = "text-multilingual-embedding-002";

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

    let url = format!(
        "https://{location}-aiplatform.googleapis.com/v1/projects/{project}/locations/{location}/publishers/google/models/{EMBEDDING_MODEL}:predict"
    );

    let body = serde_json::json!({
        "instances": [{"content": input, "task_type": "RETRIEVAL_QUERY"}]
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
