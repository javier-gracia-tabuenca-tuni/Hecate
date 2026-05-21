# Deploy Hecate on GCP VM

Runs `build_collections/build.sh` to build Qdrant collections, then deploys the API — all on one GCP VM. Embeddings via Vertex AI, no GPU needed.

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
  qdrant/build_collections \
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

## 8. Deploy the API on the VM

The API container talks to the `hecate-db` and `qdrant` containers created by `build.sh`. Connect them through a named Docker network first.

Run on **local machine** — copy API sources:

```bash
gcloud compute scp Dockerfile docker-entrypoint.sh \
  hecate-embedding:~/ \
  --zone=europe-west1-b --project=atlas-development-270609 \
  --ssh-key-file=~/.ssh/gcp_hecate

gcloud compute scp --recurse api \
  hecate-embedding:~/ \
  --zone=europe-west1-b --project=atlas-development-270609 \
  --ssh-key-file=~/.ssh/gcp_hecate
```

On VM:

```bash
# Build the API image (first build ~10 min, Rust compilation)
docker build -t hecate-api ~

# Create a shared network and attach the existing containers
docker network create hecate-net
docker network connect hecate-net hecate-db
docker network connect hecate-net qdrant

# Run the API
docker run -d \
  --name hecate-api \
  --network hecate-net \
  -p 8080:8080 \
  -v ~/gcp-key.json:/run/secrets/gcp-sa-key.json:ro \
  -e PG__PASSWORD=<your-postgres-password> \
  -e GOOGLE_CLOUD_PROJECT=atlas-development-270609 \
  -e GOOGLE_CLOUD_LOCATION=europe-west1 \
  hecate-api
```

Verify:

```bash
curl "http://localhost:8080/api/search?q=headache"
```

The API is now accessible on port 8080 of the VM's external IP.

---

## 9. Copy results back (optional — only if running API locally)

Run on **local machine** (from repo root):

```bash
scp -i ~/.ssh/gcp_hecate -r \
  $USER@$VM_IP:~/build_collections/collections/ \
  qdrant/build_collections/collections/
```

---

## 10. Delete VM when done

> **Note:** Skip this step if the API is still running on the VM.

```bash
gcloud compute instances delete hecate-embedding \
  --zone=europe-west1-b --project=atlas-development-270609
```
