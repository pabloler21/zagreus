# Optional private sync

One backend represents one personal history. Every holder of the same bearer token
can import and append all its summaries. Entries are immutable and have a random ID.
Repeating a request is safe. A conflicting ID rejects the transaction. Local deletion
never deletes the server copy. A later sync can restore it. Capacity is 1,000 entries.
Use a dedicated PostgreSQL database and keep its backups private.

## Compose

From the repository root in Bash with Docker Compose and Python installed, generate
fresh credentials for a new local installation. Save them privately before leaving
the shell. Reuse the original database password for an existing volume.

```bash
export POSTGRES_PASSWORD="$(python -c 'import secrets; print(secrets.token_hex(24))')"
export ZAGREUS_SYNC_TOKEN="$(python -c 'import secrets; print(secrets.token_hex(32))')"
docker compose -f deploy/compose.yaml config --quiet
docker compose -f deploy/compose.yaml up --build -d
curl -f http://127.0.0.1:8010/health
curl -f -H "Authorization: Bearer $ZAGREUS_SYNC_TOKEN" -H 'Content-Type: application/json' -d '[]' http://127.0.0.1:8010/sync
docker compose -f deploy/compose.yaml stop
```

## Helm

Use a dedicated namespace in your own cluster and a reachable image built from
`deploy/Dockerfile`. Use the variables above to provision a private environment file
outside this repository with restricted permissions. Each key goes on its own line.
Use the same password in POSTGRES_PASSWORD and the ZAGREUS_DATABASE_URL connection
string `postgresql://sync:PASSWORD@db/sync`. Also set ZAGREUS_SYNC_TOKEN.
Supply the file path as SYNC_ENV_FILE. The chart requires a default storage class.

```bash
helm lint deploy/chart
helm template personal deploy/chart
kubectl create namespace zagreus
kubectl -n zagreus create secret generic sync-env --from-env-file="$SYNC_ENV_FILE"
helm upgrade --install personal deploy/chart -n zagreus --set image="$IMAGE" --set-string tag="$TAG" --wait
kubectl -n zagreus port-forward svc/sync 8010:8000
```

Use the same health and sync checks in a second shell. Compose binds only to loopback
and the chart uses cluster-internal services. The mobile sync screen requires a trusted
HTTPS URL ending in /sync. Supply your own TLS termination before using it. The mobile
token is entered for each exchange. Never use a coach key as a sync token.

## Infrastructure rehearsal

From `deploy/terraform`, use Terraform 1.14.8 with `terraform init -backend=false`,
`terraform validate` and `terraform test`. The test uses a mock provider.
The Hetzner example expects an existing DNS zone, SSH key ID, administrator IPv4 /32
and a full commit SHA with a working chart. The only inbound rule permits SSH from
that address. Cloud-init bootstraps k3s, generates a private namespace secret on
the host and registers the chart with Argo CD. A pinned revision needs explicit
promotion to follow a new tag. Review and pin installer versions before real use.

`image.yml.example` is an inactive manual workflow for building the multi-architecture
image and recording the tag. It requires a configured COMMIT_EMAIL, write access to
the selected branch and package permissions. The default dev image is a placeholder.
This repository does not provide a running service.
