#!/usr/bin/env python3
"""
Smoke test: Vertex AI text-multilingual-embedding-002 connection.
Tries the configured location, then fallbacks if 404.
"""

import os
import sys
from pathlib import Path

try:
    from dotenv import load_dotenv
    dotenv_path = Path(__file__).parent / '.env'
    if dotenv_path.exists():
        load_dotenv(dotenv_path, override=True)
    else:
        print(f"ERROR: .env not found at {dotenv_path}")
        sys.exit(1)
except ImportError:
    print("ERROR: python-dotenv not installed. Run: pip install python-dotenv")
    sys.exit(1)

# Apply GOOGLE_APPLICATION_CREDENTIALS to os.environ so Google auth picks it up
creds_path = os.path.expanduser(os.environ.get("GOOGLE_APPLICATION_CREDENTIALS", ""))
if creds_path:
    os.environ["GOOGLE_APPLICATION_CREDENTIALS"] = creds_path

from google import genai
from google.genai import types

project  = os.environ.get("GOOGLE_CLOUD_PROJECT", "atlas-development-270609")
creds    = os.environ.get("GOOGLE_APPLICATION_CREDENTIALS", "")

texts = ["Myocardial infarction", "Diabetes mellitus type 2", "Hypertension"]

LOCATIONS = [
    os.environ.get("GOOGLE_CLOUD_LOCATION", "europe-north1"),
    "europe-west1",
    "europe-west4",
    "us-central1",
]
# deduplicate while preserving order
seen = set()
LOCATIONS = [l for l in LOCATIONS if not (l in seen or seen.add(l))]

print(f"Project:  {project}")
print(f"Creds:    {creds or '(default ADC)'}")
print()

for location in LOCATIONS:
    print(f"Trying location: {location} ...", end=" ", flush=True)
    try:
        client = genai.Client(vertexai=True, project=project, location=location)
        result = client.models.embed_content(
            model="text-multilingual-embedding-002",
            contents=texts,
            config=types.EmbedContentConfig(task_type="RETRIEVAL_DOCUMENT"),
        )
        embeddings = [e.values for e in result.embeddings]
        print(f"OK — {len(embeddings[0])}d")
        for text, emb in zip(texts, embeddings):
            print(f"  '{text}': [{emb[0]:.4f}, {emb[1]:.4f}, ...]")
        print(f"\nUse GOOGLE_CLOUD_LOCATION={location}")
        sys.exit(0)
    except Exception as e:
        print(f"FAIL — {e}")

print("\nAll locations failed.")
sys.exit(1)
