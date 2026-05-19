# Deploy Hecate Collection Builder on GCP VM

Runs `build_collections/build.sh` on a GCP VM — embeddings via Vertex AI, no GPU needed.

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

## 8. Copy results back

Run on **local machine** (from repo root):

```bash
scp -i ~/.ssh/gcp_hecate -r \
  $USER@$VM_IP:~/build_collections/collections/ \
  qdrant/build_collections/collections/
```

Then build Docker images:

```bash
./build.sh
```

---

## 9. Delete VM when done

```bash
gcloud compute instances delete hecate-embedding \
  --zone=europe-west1-b --project=atlas-development-270609
```
