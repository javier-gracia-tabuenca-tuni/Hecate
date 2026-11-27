# Deploy Hecate on GCP VM

Runs `generate_embeddings/build.sh` (copied to `~/build_collections` on the VM) to build Qdrant collections, then deploys the API — all on one GCP VM. Embeddings via Vertex AI, no GPU needed.

**Project:** `atlas-development-270609`  
**Zone:** `europe-west1-b`  
**VM name:** `hecate-embedding`

---

## 1. Create SSH key

```bash
ssh-keygen -t rsa -b 4096 -f ~/.ssh/gcp_hecate -C "$USER"
```

---

## 2. Create VM

```bash
gcloud compute instances create hecate-embedding \
  --project=atlas-development-270609 \
  --zone=europe-west1-b \
  --machine-type=n2-standard-4 \
  --boot-disk-size=300GB \
  --boot-disk-type=pd-ssd \
  --image-family=ubuntu-2204-lts \
  --image-project=ubuntu-os-cloud \
  --metadata="ssh-keys=$USER:$(cat ~/.ssh/gcp_hecate.pub)"
```

---

## 3. Install Dependencies on VM

```bash
gcloud compute ssh hecate-embedding \
  --zone=europe-west1-b --project=atlas-development-270609 \
  --ssh-key-file=~/.ssh/gcp_hecate
```

On VM:

```bash
# Docker
curl -fsSL https://get.docker.com | sudo sh
sudo usermod -aG docker $USER
newgrp docker

# Python
sudo apt install python3.10-venv

# PostgreSQL client (for pg_isready used by build.sh)
sudo apt install -y postgresql-client
```

---

## 4. Build and push PostgreSQL image to Artifact Registry

Run on **local machine**:

```bash
# One-time: create registry
gcloud artifacts repositories create hecate \
  --repository-format=docker \
  --location=europe-west1 \
  --project=atlas-development-270609

# Authenticate Docker
gcloud auth configure-docker europe-west1-docker.pkg.dev

# Tag and push
docker tag hecate-postgres \
  europe-west1-docker.pkg.dev/atlas-development-270609/hecate/postgres

docker push \
  europe-west1-docker.pkg.dev/atlas-development-270609/hecate/postgres
```

---

## 5. Pull PostgreSQL image on VM

On VM:

```bash
gcloud auth configure-docker europe-west1-docker.pkg.dev

docker pull europe-west1-docker.pkg.dev/atlas-development-270609/hecate/postgres
docker tag europe-west1-docker.pkg.dev/atlas-development-270609/hecate/postgres hecate-postgres
```

---

## 6. Copy build_collections folder to VM

Run on **local machine** (from repo root):

```bash
# Copy service account key
gcloud compute scp \
  /Users/javier/keys/atlas-development-270609-410deaacc58b.json \
  hecate-embedding:~/gcp-key.json \
  --zone=europe-west1-b --project=atlas-development-270609 \
  --ssh-key-file=~/.ssh/gcp_hecate

# Copy build_collections folder
gcloud compute scp --recurse \
  embeddings/generate_embeddings \
  hecate-embedding:~/build_collections \
  --zone=europe-west1-b --project=atlas-development-270609 \
  --ssh-key-file=~/.ssh/gcp_hecate
```

---

## 7. Configure and run build.sh on VM

On VM:

```bash
cd ~/build_collections

cp config.template .env
# Edit .env:
#   PG_HOST=localhost
#   PG_PASSWORD=<your postgres password>
#   QDRANT_URL=http://localhost:6333
#   GOOGLE_CLOUD_PROJECT=atlas-development-270609
#   GOOGLE_CLOUD_LOCATION=europe-north1
#   GOOGLE_APPLICATION_CREDENTIALS=/home/$USER/gcp-key.json
nano .env

# Set credentials and run
export GOOGLE_APPLICATION_CREDENTIALS=~/gcp-key.json
./build.sh
```

The script starts postgres and qdrant containers automatically, then runs the collection builder. Collections are written to `~/build_collections/collections/`.

---

## 8. Build and push the API image to Artifact Registry

Run on **local machine**:

```bash
# Build for linux/amd64 (GCP VM target; required when building on Apple Silicon)
docker build --platform linux/amd64 -t hecate-api .

# Tag and push
docker tag hecate-api \
  europe-west1-docker.pkg.dev/atlas-development-270609/hecate/api

docker push \
  europe-west1-docker.pkg.dev/atlas-development-270609/hecate/api
```

---

## 9. Pull and run the API on the VM

The API container talks to the `hecate-db` and `qdrant` containers created by `build.sh`. They need a shared Docker network.

On VM:

```bash
# Pull
docker pull europe-west1-docker.pkg.dev/atlas-development-270609/hecate/api
docker tag europe-west1-docker.pkg.dev/atlas-development-270609/hecate/api hecate-api

# Create shared network and attach existing containers
docker network create hecate-net
docker network connect hecate-net hecate-db
docker network connect hecate-net qdrant

# Run the API + UI
docker run -d \
  --name hecate-api \
  --network hecate-net \
  -p 8000:8000 \
  -p 8080:8080 \
  -v ~/gcp-key.json:/run/secrets/gcp-sa-key.json:ro \
  -e PG__PASSWORD=<your-postgres-password> \
  -e GOOGLE_CLOUD_PROJECT=atlas-development-270609 \
  -e GOOGLE_CLOUD_LOCATION=europe-west1 \
  hecate-api
```

Verify:

```bash
curl "http://localhost:8000/api/search?q=headache"
```

UI is served at port 8000 (nginx). API is served directly at port 8080 and also proxied via nginx at `http://localhost:8000/api`.

---

## 10. Access the API via SSH tunnel

Forwards VM ports to localhost without opening a firewall rule.

Run on **local machine**:

```bash
gcloud compute ssh hecate-embedding \
  --zone=europe-west1-b --project=atlas-development-270609 \
  --ssh-key-file=~/.ssh/gcp_hecate \
  -- -L 8000:localhost:8000 -L 8080:localhost:8080 -N
```

- UI: `http://localhost:8000`
- API: `http://localhost:8080/api/search?q=headache`

---

## 11. Copy results back (optional — only if running API locally)

Run on **local machine** (from repo root):

```bash
scp -i ~/.ssh/gcp_hecate -r \
  $USER@$VM_IP:~/build_collections/collections/ \
  embeddings/output_embeddings/qdrant_storage/
```

---

## 12. Delete VM when done

> **Note:** Skip this step if the API is still running on the VM.

```bash
gcloud compute instances delete hecate-embedding \
  --zone=europe-west1-b --project=atlas-development-270609
```
