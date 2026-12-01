# GCP VM: generate the data and run Hecate

All data generation and the running Hecate live on one VM. Embeddings come from Vertex AI, so no GPU is needed.

| | |
|---|---|
| Project / zone | `atlas-development-270609` / `europe-west1-b` |
| VM | `hecate-embedding`, n2-standard-4 (4 vCPU, 15 GB RAM), 300 GB SSD, Ubuntu 22.04 |
| Repo copy on the VM | `~/hecate` (synced with rsync; not a git checkout) |
| Service account key | `~/gcp-key.json` (Vertex AI access) |

## 1. Access

The SSH key `~/.ssh/gcp_hecate_nopass` is stored **only in this instance's metadata**. Use plain `ssh`/`scp`/`rsync`:
`gcloud compute ssh` would add the key to the project-wide metadata.

```bash
VM_IP=$(gcloud compute instances describe hecate-embedding --zone=europe-west1-b \
  --format='value(networkInterfaces[0].accessConfigs[0].natIP)')     # ephemeral IP
ssh -i ~/.ssh/gcp_hecate_nopass -o UserKnownHostsFile=~/.ssh/google_compute_known_hosts javier@$VM_IP
```

To add a new key to this VM only, append `javier:<public key>` to the instance's `ssh-keys` metadata
(`gcloud compute instances add-metadata hecate-embedding --metadata-from-file ssh-keys=<file with all keys>`).

## 2. Create the VM (only if it does not exist)

```bash
gcloud compute instances create hecate-embedding --project=atlas-development-270609 --zone=europe-west1-b \
  --machine-type=n2-standard-4 --boot-disk-size=300GB --boot-disk-type=pd-ssd \
  --image-family=ubuntu-2204-lts --image-project=ubuntu-os-cloud
```

On the VM: install Docker (`curl -fsSL https://get.docker.com | sudo sh && sudo usermod -aG docker $USER`),
`sudo apt install -y python3-venv python3-yaml unzip rsync`, and copy the service account key to `~/gcp-key.json`.

## 3. Sync the repo (from the local machine, repo root)

```bash
rsync -az -e "ssh -i ~/.ssh/gcp_hecate_nopass" \
  --exclude .git --exclude node_modules --exclude target --exclude work/ --exclude venv \
  --exclude output_postgres_db/ --exclude 3_OutputEmbeddings/ \
  ./ javier@$VM_IP:~/hecate/
```

The first sync must include `DATA/Vocabulary/` and `DATA/Cooccurrence/` (zip + PHOEBE.csv). The outputs stay on the VM; copy their
`README.md`, `log.txt`, `validation_report.txt` and `build_stats_*.json` back to commit them.

## 4. Generate the data (on the VM)

Long runs are started detached (`setsid nohup ... &`), so they survive the SSH session.

```bash
cd ~/hecate
DATA/xCopyToPostgres/generate_postgres_db/generate_postgres_db.sh            # ~15 min
cd DATA/Embeddings/2_GenerateEmbeddings
GOOGLE_APPLICATION_CREDENTIALS=~/gcp-key.json setsid nohup ./build.sh --workers 24 --fresh \
  < /dev/null > /tmp/build_emb.out 2>&1 &                                  # several hours
tail -f ~/hecate/DATA/Embeddings/3_OutputEmbeddings/log.txt
```

## 5. Run Hecate (on the VM)

Only once the embedding build has finished (two Qdrant instances must not share the storage folder).

```bash
cd ~/hecate
GCP_KEY_PATH=~/gcp-key.json docker compose up -d --build
docker logs -f hecate          # first start: Postgres restore, then all services
```

## 6. Use it from the local machine (SSH tunnel)

```bash
ssh -i ~/.ssh/gcp_hecate_nopass -N -L 8000:localhost:8000 -L 8080:localhost:8080 javier@$VM_IP
```

- UI: http://localhost:8000
- API: http://localhost:8080/api/search?q=Lorlatinibi
