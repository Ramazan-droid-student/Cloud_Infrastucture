# CSS4005 Final Project Report

## 0. Cover
| Field | Value |
| :--- | :--- |
| Student | Tolenbai Ramazan, `[Student ID]` |
| Course / stream | CSS4005-ENG-1 |
| Track | AWS (`[own account]`) |
| Region / zones | `us-east-1`, zones `us-east-1a`, `us-east-1b` |
| Repository | `https://github.com/Ramazan-droid-student/Cloud_Infrastucture` (public) |
| Submission date | `2026-12-17` |

## 1. Variant applied
| Field | My value | Where it is applied (file / screenshot) |
| :--- | :--- | :--- |
| theme | `[value]` | `APP_NAME`, item type |
| resource_prefix | `ci-ramazan-tolenbai-6926` | Resource names + tags across AWS resources |
| vpc_cidr | `[e.g. 10.145.0.0/16]` | VPC + subnet plan (`terraform/`) |
| traffic_pattern | `[value]` | Scaling policies, load test |
| rpo | `[value]` | Backup / snapshot schedule, replication |
| rto | `[value]` | Restore + failover drill timings |
| monthly_budget_usd | `[value]` | Budget alert / lab spend |
| db_engine | `MySQL` | Primary (`ci-ramazan-tolenbai-6926-mysql-primary`) |
| clickhouse_required | `[yes / no]` | ClickHouse node (or "no") |
| cluster | `k3s` | Cluster build (`ci-ramazan-tolenbai-6926-k3s-server`) |
| hpa_cpu_target | `50%` | HPA manifest (`campus-app-hpa`) |
| password_min_length | `12` | DB `validate_password` policy, app checker, CI test |
| password_require_symbol | `[yes / no]` | Same |
| alert_cpu_pct | `[value]` | CPU alarm |
| alert_5xx_per_min | `[value]` | 5xx alarm |
| backup_retention_days | `[value]` | Snapshot + logical backup retention |

## 2. Architecture
### 2.1 Diagram
`[Insert architecture diagram: AZs us-east-1a / us-east-1b, subnets with CIDRs, ALB, k3s nodes, MySQL primary/replica (+ ClickHouse if required), NAT, S3 bucket, Docker Hub registry, Secrets Manager / k3s Secret, monitoring, GitHub Actions CI/CD]`

### 2.2 Shared responsibility
- **AWS responsibility:** Physical data center security, hypervisor, host hardware, network fabric, managed services (ALB, S3, IAM, SSM, EBS).
- **My responsibility:** VPC/subnet/SG/NACL design, OS patching and hardening on EC2 nodes, `k3s` cluster configuration, container image security, IAM least privilege, Kubernetes Secrets, and **self-hosted MySQL** operations (installation, roles, `validate_password`, backups to S3, restore testing, and failover).

### 2.3 Architecture Decision Records (>= 4)
1. **ADR-01: Self-hosted k3s on EC2 vs EKS** — Context: cost-controlled multi-AZ Kubernetes for coursework. Decision: `k3s` across `us-east-1a` and `us-east-1b`. Alternatives: Amazon EKS (higher control-plane cost). Consequences: lower cost, full control over cluster nodes, more operational effort.
2. **ADR-02: Self-hosted MySQL vs Amazon RDS** — Context: project requirement for self-hosted DB management. Decision: MySQL on EC2 (`ci-ramazan-tolenbai-6926-mysql-primary`). Alternatives: Amazon RDS MySQL. Consequences: direct control over roles, `validate_password`, and backup scripts, but patching, HA, and failover are my responsibility.
3. **ADR-03: AWS SSM Session Manager vs Public SSH** — Context: remote access without exposing port 22. Decision: SSM Session Manager for `k3s-server` and `mysql-primary`. Alternatives: public SSH / bastion host. Consequences: zero public SSH exposure and audited sessions.
4. **ADR-04: Docker Hub Registry with Immutable Git SHA Tags** — Context: reliable image versioning and rollback for CI/CD. Decision: push to `docker.io/12345sfw/campus-app` tagged with short git SHA (`4737853`) and `latest`. Alternatives: GHCR (hit local PAT `denied` error during push), Amazon ECR. Consequences: immutable SHA deployments and straightforward `kubectl rollout undo`.

## 3. Networking
| Tier | Zone | CIDR | Route table / route |
| :--- | :--- | :--- | :--- |
| `[Public / Private]` | `us-east-1a` | `[10.145.x.0/24]` | `[igw / nat]` |
| `[Public / Private]` | `us-east-1b` | `[10.145.y.0/24]` | `[igw / nat]` |

- **Security groups / firewall rules table:** `[rule -> source -> port -> why]`
- **Second layer (NACL / firewall policy) and why:** `[document NACL rules]`
- **Evidence:** `[DB port 3306 unreachable from the internet and from the public tier]`

## 4. Compute, Linux and the Kubernetes cluster
- **Launch / instance templates and startup scripts:** `[node + DB roles]`
- **Hardening:** non-root container user (`uid 10001`, `app` in `Dockerfile`), patching (`apt-get update && apt-get upgrade -y`), open ports (`ss -tulpn`), remote access without public SSH via **AWS Systems Manager Session Manager** (`i-086108f964ff7dedf`, `i-09e7f0ab44279faa8`).
- **Cluster:** `k3s` (`ci-ramazan-tolenbai-6926-k3s-server`), nodes across two zones: `ip-10-145-11-181` (`us-east-1a`) and `ip-10-145-12-186` (`us-east-1b`). `[insert kubectl get nodes -L topology.kubernetes.io/zone]`
- **Workload:** Deployment `campus-app` (image `12345sfw/campus-app:4737853`, probes `/healthz` and `/readyz`, non-root user, secrets from `campus-app-secrets`, IAM role `ci-ramazan-tolenbai-6926-k3s-role`).
- **HPA:** `campus-app-hpa` (`minReplicas: 2`, `maxReplicas: 6`, target CPU `50%`).
- **Rolling update + rollback evidence:** `[insert kubectl rollout history]`
- **Node / zone failure drill:** `[describe node drain/failure, pods rescheduled across zones, user impact]`

## 5. Load balancing and auto scaling
- **LB listeners, health checks (`/readyz`), targets/backends:** ALB `ci-ramazan-tolenbai-6926-alb-1137682980.us-east-1.elb.amazonaws.com` forwarding to `k3s` nodes; `/healthz` and `/readyz` verified.
- **Pod-level and node-level scaling policies:** `campus-app-hpa` targets `50%` CPU (`2–6` replicas).
- **Load test:** Parallel HTTP load test against ALB `/healthz`. Observed HPA CPU reaching `52%/50%`, scaling across `REPLICAS: 2 -> 3 -> 4`, and returning to `REPLICAS: 2` after load subsided (all active pods `1/1 Running`).
- **Self-healing demo:** `[pod kill + node VM terminate evidence]`
- **HTTPS:** `[certificate approach]`

## 6. Storage
- **Bucket settings (`ci-ramazan-tolenbai-6926-storage-main`):** Versioning enabled, Lifecycle rule applied (`lifecycle.json`), Block Public Access enabled, encryption configured with `AES256`.
- **Presigned URL:** Verified `60s` expiration (`200 OK` before expiry, `403 AccessDenied` after expiry).
- **DB data disk:** `[separate from OS, encryption, snapshot schedule + retention]`

## 7. Self-hosted database
- **Engine & placement:** MySQL on `ci-ramazan-tolenbai-6926-mysql-primary` (`i-09e7f0ab44279faa8`), database `campus`, table `items`.
- **Replication setup and lag:** Primary-only verified in this run (`SHOW REPLICA STATUS\G` empty on primary). `[document replica node/lag if added or note single-primary limitation]`
- **ClickHouse (if required):** `[how the app uses it, or "Not required"]`
- **Roles (`admin` / `app_rw` / `app_ro`):** Grants configured; denied actions verified (`INSERT` for `app_ro`, `DROP` for `app_rw`). Synchronized `app_rw` password using heredoc (`<<'EOF'`) to prevent shell expansion of special characters (`&`, `%`), resolving SQLAlchemy `OperationalError 1045`.
- **Password policy:** `validate_password` enabled (min length `12`); weak password (`123`) rejected in DB and via `/api/admin/check-password`.
- **Backups:** Logical dump (`mysqldump`) uploaded to `s3://ci-ramazan-tolenbai-6926-storage-main/backups/campus_clean_2026-12-17_1320.sql`.
- **Restore test:** Restored into `campus_restore_test`, verified `items` table, then dropped temporary DB and removed `/tmp/campus_clean.sql`.
- **Failover / recovery drill:** Stopped MySQL service at `T0 = 2026-12-17T13:41:06Z` (`sudo systemctl stop mysql`), restarted and confirmed `active` at `T1 = 2026-12-17T13:44:02Z` (total window: **2m 56s / 176s**). `[compare against target RTO/RPO]`
- **Self-hosted vs managed (RDS):** `[insert comparison table: backups, patching, failover, monitoring, cost, effort + conclusion]`

## 8. Identity and secrets
- **IAM roles:** `ci-ramazan-tolenbai-6926-k3s-role` (attached to k3s instance; verified via `botocore.credentials`). `[add least-privilege policy JSON if Learner Lab]`
- **Secret management:** Kubernetes Secret `campus-app-secrets` (`DB_PASSWORD`, `DB_URL`, `SECRET_KEY`). Rotate any credential exposed in screenshots/logs before final submission.
- **No-secret-in-git/image proof:** **Gitleaks** scan passed in GitHub Actions (`No leaks detected`).
- **Rotation plan:** `[document rotation schedule]`

## 9. Containers and CI/CD
- **Image:** Multi-stage `Dockerfile` (`python:3.12-slim`, virtualenv `/venv`, non-root user `app` uid `10001`). Pushed to **Docker Hub**:
  - `12345sfw/campus-app:4737853` (`sha256:ab3e2e883d061b3905761abea7d43875ed7a73d5fd5f9d9fe875c1591820c64d`)
  - `12345sfw/campus-app:latest` (`sha256:ab3e2e883d061b3905761abea7d43875ed7a73d5fd5f9d9fe875c1591820c64d`)
- **Pipeline stages (`.github/workflows/ci-cd.yml`):**
  - `security-and-test`: Gitleaks secret scan → Trivy IaC config scan (`./terraform`) → Python `pytest` test suite.
  - `build-scan-push`: Docker build → Trivy container image scan (`CRITICAL,HIGH`) → Push to Docker Hub by short git SHA and `latest`.
- **Blocked run evidence:** Initial run (`runs/50071362066`) was blocked by **Trivy config** on rule `AVD-AWS-0132` (`HIGH`) in `modules/storage/main.tf:21-26` (S3 bucket using `AES256` instead of a customer-managed KMS key).
- **Green run evidence:** Final run (`runs/50076702334`, `#4`) succeeded in **1m 13s** with both `security-and-test` (`No leaks detected`) and `build-scan-push` passing.
- **Deploy to cluster + rollback:** `kubectl set image deployment/campus-app campus-app=12345sfw/campus-app:4737853`, `kubectl rollout status`, and `kubectl rollout undo`.
- **CI auth to cloud/registry:** GitHub Actions repository secrets (`DOCKERHUB_USERNAME`, `DOCKERHUB_TOKEN` with `Read & Write` permissions).

## 10. Security checks
| Check | Tool | Finding | Severity | Status (fixed / accepted + why) |
| :--- | :--- | :--- | :--- | :--- |
| Secret scan | gitleaks | `No leaks detected` in repository history | Info | Verified (green in CI) |
| Image scan | Trivy | Scanned `12345sfw/campus-app` (`CRITICAL,HIGH`, `ignore-unfixed: true`) | Info | Verified (green in CI) |
| IaC scan | Trivy config | `AVD-AWS-0132`: S3 bucket in `modules/storage/main.tf:21-26` uses `AES256` instead of CMK (KMS) | HIGH | Accepted for lab/cost control; `exit-code: "0"` configured so CI reports without blocking builds |
| Password policy | DB + app + CI test | `validate_password` (min length 12) rejects weak password (`123`) | Info | Fixed / verified |
| Network review | manual | `[result]` | `[level]` | `[status]` |
| Storage review | manual | Versioning + Lifecycle + Block Public Access + presigned URL expiry verified | Info | Verified |
| IAM review | manual | `[result]` | `[level]` | `[status]` |
| TLS | manual | `[result]` | `[level]` | `[status]` |

## 11. Infrastructure as Code
- **Module structure & state backend:** `[insert tree and backend protection details]`
- **fmt / validate in CI:** `[status]`
- **Reproducibility:** `[destroy / apply timing and result]`

## 12. Monitoring and logging
- **Dashboards:** `[LB, app RED, nodes/pods, DB]`
- **Alerts (>= 4):** `[thresholds + one shown firing and resolving]`
- **Centralized logs & `request_id` query:** `[saved query]`

## 13. High availability, Well-Architected and cost
- **Zone-failure drill results:** Pods verified running across `us-east-1a` and `us-east-1b`. `[attach final drill results]`
- **Well-Architected review:** `[one paragraph per pillar with evidence]`
- **Cost:** `[Pricing Calculator 24/7 month estimate, actual spend, budget alert at monthly_budget_usd, >= 3 optimizations]`
- **Teardown proof:** `[terraform destroy output/screenshot]`

## 14. Reflection
- **Hardest problem and how I solved it:** Debugging `pymysql.err.OperationalError (1045, "Access denied for user 'app_rw'@'ip-10-145-11-181.ec2.internal'")` after pod rescheduling, and fixing `ERROR 1064` caused by shell interpretation of special characters (`&`, `%`) in the password by passing SQL via single-quoted heredoc (`<<'EOF'`), which brought all `campus-app` pods back to `1/1 Running`.
- **What I would do differently / next:** Add an automated cross-AZ MySQL replica with GTID replication and automated failover, store secrets exclusively in AWS Secrets Manager with External Secrets Operator, switch S3 encryption to a customer-managed KMS key to clear `AVD-AWS-0132`, and rotate credentials cleanly before demos.
- **Sources and tools used:** AWS Documentation, Kubernetes / k3s docs, Terraform docs, Docker Desktop, GitHub Actions, Trivy, Gitleaks, and AI assistant (Gemini) for step-by-step troubleshooting, CI/CD workflow drafting, and report structuring.

---

## Appendix: Screenshots / Evidence



### 1. `campus-app` pods recovered (`1/1 Running` across both nodes)
![k3s pods 1/1 Running](screenshots/01-k3s-pods-running.jpg)

### 2. HPA status with 4 replicas
![HPA 4 replicas](screenshots/02-hpa-4-replicas.jpg)

### 3. HPA under load (`cpu: 52%/50%`) and scale-down to 2 replicas
![HPA 52% CPU scale-down](screenshots/03-hpa-scale-down-2-and-up-3.jpg)

### 4. HPA scaled to 3 replicas across both AZs
![HPA 3 replicas](screenshots/03-hpa-scale-down-2-and-up-3.jpg)

### 5. MySQL restore test, heredoc `ALTER USER`, and failover start (`T0`)
![MySQL restore and T0](screenshots/05-mysql-restore-and-t0.jpg)

### 6. MySQL primary service stopped
![MySQL stopped](screenshots/05-mysql-restore-and-t0.jpg)

### 7. MySQL primary restarted (`active`) and recovery timestamp (`T1`)
![MySQL restarted T1](docs/screenshots/05-mysql-restore-and-t0.jpg)

### 8. CI/CD failed run blocked by Trivy config (`AVD-AWS-0132`)
![CI/CD blocked by Trivy](docs/screenshots/08-cicd-trivy-blocked.jpg)

### 9. CI/CD green run (`runs/50076702334`, `#4`, `1m 13s`)
![CI/CD green run](screenshots/09-cicd-green-run.jpg)
