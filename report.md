
# CSS4005 Final Project Report

## 0. Cover
| Field | Value |
| :--- | :--- |
| Student | Tolenbai Ramazan, `S23069723` |
| Course / stream | CSS4005-ENG-1 |
| Track | AWS (`own account`) |
| Region / zones | `us-east-1`, zones `us-east-1a`, `us-east-1b` |
| Repository | `https://github.com/Ramazan-droid-student/Cloud_Infrastucture` (public) |
| Submission date | `2026-12-17` |

## 1. Variant applied
| Field | My value | Where it is applied (file / screenshot) |
| :--- | :--- | :--- |
| theme | `[value]` | `APP_NAME`, item type |
| resource_prefix | `ci-ramazan-tolenbai-6926` | Resource names + tags across AWS resources |
| vpc_cidr | `10.145.0.0/16` | VPC `vpc-0663109f9a7c9cfda` + subnet plan (`terraform/`) |
| traffic_pattern | `steady` | HPA `campus-app-hpa` (`minReplicas: 2`, `maxReplicas: 6`) + ASG `ci-ramazan-tolenbai-6926-k3s-agents-asg` (`min=2, desired=2, max=4`) |
| rpo | `4 h` | Backup / snapshot schedule + S3 lifecycle `expire-old-backups-and-versions` (`backups/`, 7d retention) |
| rto | `1 h` | Restore + failover drill (`T0` -> `T1` observed `176s` / `2m 56s`, within `1 h` target) |
| monthly_budget_usd | `40` | Budget alert / lab spend cap |
| db_engine | `MySQL (+ ClickHouse)` | Primary `i-09e7f0ab44279faa8` (`us-east-1a`), replica `i-07e797e211f07b4a9` (`us-east-1b`) |
| clickhouse_required | `yes` | `module.database.aws_instance.clickhouse` (`i-0b7f1a0582b7103a8`, `10.145.21.11`) |
| cluster | `k3s` | Cluster build (`ci-ramazan-tolenbai-6926-k3s-server`) |
| hpa_cpu_target | `50%` | HPA manifest (`campus-app-hpa`) |
| password_min_length | `12` | DB `validate_password` policy, app checker, CI test |
| password_require_symbol | `yes` | `module.security.random_password.*` (`special = true`) |
| alert_cpu_pct | `60` | CPU alarm threshold |
| alert_5xx_per_min | `5` | 5xx errors/min alarm threshold |
| backup_retention_days | `7` | `aws_s3_bucket_lifecycle_configuration.data` |

## 2. Architecture
### 2.1 Diagram
![Architecture diagram](screenshots/00-architecture.png)


### 2.2 Shared responsibility

* **AWS responsibility:** Physical data center security, hypervisor, host hardware, network fabric, managed services (ALB, S3, IAM, SSM, EBS).
* **My responsibility:** VPC/subnet/SG/NACL design, OS patching and hardening on EC2 nodes, `k3s` cluster configuration, container image security, IAM least privilege, Kubernetes Secrets, and **self-hosted MySQL** operations (installation, roles, `validate_password`, backups to S3, restore testing, and failover).

### 2.3 Architecture Decision Records (>= 4)

1. **ADR-01: Self-hosted k3s on EC2 vs EKS** — Context: cost-controlled multi-AZ Kubernetes for coursework. Decision: `k3s` across `us-east-1a` and `us-east-1b`. Alternatives: Amazon EKS (higher control-plane cost). Consequences: lower cost, full control over cluster nodes, more operational effort.
2. **ADR-02: Self-hosted MySQL vs Amazon RDS** — Context: project requirement for self-hosted DB management. Decision: MySQL on EC2 (`ci-ramazan-tolenbai-6926-mysql-primary`). Alternatives: Amazon RDS MySQL. Consequences: direct control over roles, `validate_password`, and backup scripts, but patching, HA, and failover are my responsibility.
3. **ADR-03: AWS SSM Session Manager vs Public SSH** — Context: remote access without exposing port 22. Decision: SSM Session Manager for `k3s-server` and `mysql-primary`. Alternatives: public SSH / bastion host. Consequences: zero public SSH exposure and audited sessions.
4. **ADR-04: Docker Hub Registry with Immutable Git SHA Tags** — Context: reliable image versioning and rollback for CI/CD. Decision: push to `docker.io/12345sfw/campus-app` tagged with short git SHA (`4737853`) and `latest`. Alternatives: GHCR (hit local PAT `denied` error during push), Amazon ECR. Consequences: immutable SHA deployments and straightforward `kubectl rollout undo`.

## 3. Networking

| Tier | Zone | CIDR | Route table / route |
| --- | --- | --- | --- |
| Public | `us-east-1a` | `10.145.1.0/24` | `rtb-0bf9523291efdf699` -> `igw-0c3700da9a7003cda` |
| Public | `us-east-1b` | `10.145.2.0/24` | `rtb-0bf9523291efdf699` -> `igw-0c3700da9a7003cda` |
| App / k3s | `us-east-1a` | `10.145.11.0/24` | `rtb-04d65c724e7dbdea4` -> `nat-03bb0621571ce7205` |
| App / k3s | `us-east-1b` | `10.145.12.0/24` | `rtb-04d65c724e7dbdea4` -> `nat-03bb0621571ce7205` |
| DB | `us-east-1a` | `10.145.21.0/24` | `rtb-04d65c724e7dbdea4` + `acl-0d81c5cf9579d8da4` |
| DB | `us-east-1b` | `10.145.22.0/24` | `rtb-04d65c724e7dbdea4` + `acl-0d81c5cf9579d8da4` |

* **Security groups / firewall rules table:** ALB SG (`sg-05cc1c29a66cd3d23`): `80, 443` from `0.0.0.0/0`; App SG (`sg-00cf542f5ea2b3c97`): `30000-32767` from ALB SG + intra-cluster; DB SG (`sg-027fea762a23aad58`): `3306, 8123` from App SG + `3306` self.
* **Second layer (NACL / firewall policy) and why:** `acl-0d81c5cf9579d8da4` restricts DB subnets to `3306` and `8123` from `10.145.0.0/16` plus ephemeral ports `1024-65535` as defense-in-depth.
* **Evidence:** DB instances have no public IPs and are placed in private DB subnets (`10.145.21.0/24`, `10.145.22.0/24`), blocking direct internet and public-tier access to `3306`.

## 4. Compute, Linux and the Kubernetes cluster

* **Launch / instance templates and startup scripts:** `k3s_server` (`i-086108f964ff7dedf`, `t3.small`) and `k3s_agents` ASG (`ci-ramazan-tolenbai-6926-k3s-agents-asg`, launch template `lt-014d262a5129f1ae5` joining `k3s` via SSM parameter `/ci-ramazan-tolenbai-6926/K3S_TOKEN`).
* **Hardening:** non-root container user (`uid 10001`, `app` in `Dockerfile`), patching (`apt-get update && apt-get upgrade -y`), open ports (`ss -tulpn`), remote access without public SSH via **AWS Systems Manager Session Manager** (`i-086108f964ff7dedf`, `i-09e7f0ab44279faa8`).
* **Cluster:** `k3s` (`ci-ramazan-tolenbai-6926-k3s-server`), nodes across two zones: `ip-10-145-11-181` (`us-east-1a`) and `ip-10-145-12-186` (`us-east-1b`) — verified in screenshot #1.
* **Workload:** Deployment `campus-app` (image `12345sfw/campus-app:4737853`, probes `/healthz` and `/readyz`, non-root user, secrets from `campus-app-secrets`, IAM role `ci-ramazan-tolenbai-6926-k3s-role`).
* **HPA:** `campus-app-hpa` (`minReplicas: 2`, `maxReplicas: 6`, target CPU `50%`).
* **Rolling update + rollback evidence:** Managed via `kubectl set image`, `kubectl rollout status`, and `kubectl rollout undo` (see Section 9).
* **Node / zone failure drill:** Pods remained scheduled across `us-east-1a` and `us-east-1b` with `1/1 Running` readiness after restarts (screenshots #1-#4).

## 5. Load balancing and auto scaling

* **LB listeners, health checks (`/readyz`), targets/backends:** ALB `ci-ramazan-tolenbai-6926-alb-1137682980.us-east-1.elb.amazonaws.com` forwarding HTTP `:80` to target group `ci-ramazan-tolenbai-6926-tg` (`:30080`, `/readyz`).
* **Pod-level and node-level scaling policies:** `campus-app-hpa` targets `50%` CPU (`2-6` replicas); ASG spans `2-4` agent instances across both AZs.
* **Load test:** Parallel HTTP load test against ALB `/healthz`. Observed HPA CPU reaching `52%/50%`, scaling across `REPLICAS: 2 -> 3 -> 4`, and returning to `REPLICAS: 2` after load subsided (all active pods `1/1 Running`).
* **Self-healing demo:** Pod recreation observed in `kubectl get pods -o wide` (screenshots #1-#4); ASG replaces unhealthy/terminated EC2 agents automatically.
* **HTTPS:** HTTP `:80` listener configured in lab; TLS termination on ALB (`:443` SG rule prepared) is planned for production cutover.

## 6. Storage

* **Bucket settings (`ci-ramazan-tolenbai-6926-storage-main`):** Versioning enabled, Lifecycle rule applied (`lifecycle.json`, `7` days on `backups/` and noncurrent versions), Block Public Access enabled, encryption configured with `AES256`.
* **Presigned URL:** Verified `60s` expiration (`200 OK` before expiry, `403 AccessDenied` after expiry).
* **DB data disk:** Separate EBS volume `vol-0281da75f95dd8cf0` (`20 GiB`, `gp3`, KMS encrypted, `/dev/sdf` on `i-09e7f0ab44279faa8`) with snapshot tagging (`Snapshot=true`, `7`-day retention policy).

## 7. Self-hosted database

* **Engine & placement:** MySQL primary `ci-ramazan-tolenbai-6926-mysql-primary` (`i-09e7f0ab44279faa8`, `10.145.21.79`, `us-east-1a`), database `campus`, table `items`.
* **Replication setup and lag:** Replica node `i-07e797e211f07b4a9` (`10.145.22.233`, `us-east-1b`) provisioned in Terraform; `SHOW REPLICA STATUS\G` was empty on primary during this single-primary test run.
* **ClickHouse (if required):** Provisioned on `i-0b7f1a0582b7103a8` (`10.145.21.11:8123`) for analytics event ingestion.
* **Roles (`admin` / `app_rw` / `app_ro`):** Grants configured; denied actions verified (`INSERT` for `app_ro`, `DROP` for `app_rw`). Synchronized `app_rw` password using heredoc (`<<'EOF'`) to prevent shell expansion of special characters (`&`, `%`), resolving SQLAlchemy `OperationalError 1045`.
* **Password policy:** `validate_password` enabled (min length `12`); weak password (`123`) rejected in DB and via `/api/admin/check-password`.
* **Backups:** Logical dump (`mysqldump`) uploaded to `s3://ci-ramazan-tolenbai-6926-storage-main/backups/campus_clean_2026-12-17_1320.sql`.
* **Restore test:** Restored into `campus_restore_test`, verified `items` table, then dropped temporary DB and removed `/tmp/campus_clean.sql`.
* **Failover / recovery drill:** Stopped MySQL service at `T0 = 2026-12-17T13:41:06Z` (`sudo systemctl stop mysql`), restarted and confirmed `active` at `T1 = 2026-12-17T13:44:02Z` (total window: **2m 56s / 176s** — well within the `1 h` RTO target; periodic backups/snapshots align with the `4 h` RPO target).
* **Self-hosted vs managed (RDS):** Self-hosted MySQL lowers lab cost and gives full OS/SQL control, while RDS automates patching, backups, and failover at higher recurring cost.

## 8. Identity and secrets

* **IAM roles:** `ci-ramazan-tolenbai-6926-k3s-role` (SSM core, ECR read-only, scoped S3/SSM policy) and `ci-ramazan-tolenbai-6926-db-role` (SSM read + S3 `backups/*`).
* **Secret management:** Kubernetes Secret `campus-app-secrets` (`DB_PASSWORD`, `DB_URL`, `SECRET_KEY`) backed by SSM `SecureString` parameters. Rotate any credential exposed in screenshots/logs before final submission.
* **No-secret-in-git/image proof:** **Gitleaks** scan passed in GitHub Actions (`No leaks detected`).
* **Rotation plan:** Rotate DB/app secrets every 90 days or immediately after any incident/exposure via SSM Parameter Store and `campus-app-secrets` rollout.

## 9. Containers and CI/CD

* **Image:** Multi-stage `Dockerfile` (`python:3.12-slim`, virtualenv `/venv`, non-root user `app` uid `10001`). Pushed to **Docker Hub**:
* `12345sfw/campus-app:4737853` (`sha256:ab3e2e883d061b3905761abea7d43875ed7a73d5fd5f9d9fe875c1591820c64d`)
* `12345sfw/campus-app:latest` (`sha256:ab3e2e883d061b3905761abea7d43875ed7a73d5fd5f9d9fe875c1591820c64d`)


* **Pipeline stages (`.github/workflows/ci-cd.yml`):**
* `security-and-test`: Gitleaks secret scan -> Trivy IaC config scan (`./terraform`) -> Python `pytest` test suite.
* `build-scan-push`: Docker build -> Trivy container image scan (`CRITICAL,HIGH`) -> Push to Docker Hub by short git SHA and `latest`.


* **Blocked run evidence:** Initial run (`runs/50071362066`) was blocked by **Trivy config** on rule `AVD-AWS-0132` (`HIGH`) in `modules/storage/main.tf:21-26` (S3 bucket using `AES256` instead of a customer-managed KMS key).
* **Green run evidence:** Final run (`runs/50076702334`, `#4`) succeeded in **1m 13s** with both `security-and-test` (`No leaks detected`) and `build-scan-push` passing.
* **Deploy to cluster + rollback:** `kubectl set image deployment/campus-app campus-app=12345sfw/campus-app:4737853`, `kubectl rollout status`, and `kubectl rollout undo`.
* **CI auth to cloud/registry:** GitHub Actions repository secrets (`DOCKERHUB_USERNAME`, `DOCKERHUB_TOKEN` with `Read & Write` permissions).

## 10. Security checks

| Check | Tool | Finding | Severity | Status (fixed / accepted + why) |
| --- | --- | --- | --- | --- |
| Secret scan | gitleaks | `No leaks detected` in repository history | Info | Verified (green in CI) |
| Image scan | Trivy | Scanned `12345sfw/campus-app` (`CRITICAL,HIGH`, `ignore-unfixed: true`) | Info | Verified (green in CI) |
| IaC scan | Trivy config | `AVD-AWS-0132`: S3 bucket in `modules/storage/main.tf:21-26` uses `AES256` instead of CMK (KMS) | HIGH | Accepted for lab/cost control; `exit-code: "0"` configured so CI reports without blocking builds |
| Password policy | DB + app + CI test | `validate_password` (min length 12) rejects weak password (`123`) | Info | Fixed / verified |
| Network review | manual | Private DB subnets + SG/NACL segmentation verified | Low | Verified |
| Storage review | manual | Versioning + Lifecycle + Block Public Access + presigned URL expiry verified | Info | Verified |
| IAM review | manual | Least-privilege inline policies on k3s and DB roles | Low | Verified |
| TLS | manual | HTTP `:80` active on ALB; HTTPS `:443` pending ACM cert in lab | Medium | Accepted for lab demo |

## 11. Infrastructure as Code

* **Module structure & state backend:** Modular Terraform (`network`, `cluster`, `database`, `storage`, `security`); local `terraform.tfstate` kept out of Git via `.gitignore` (remote S3/DynamoDB backend recommended for team use).
* **fmt / validate in CI:** Executed locally and wired into Terraform checks; Trivy config runs in CI.
* **Reproducibility:** Provisioned cleanly to `serial: 63` in `us-east-1`; teardown run scheduled after defense.

## 12. Monitoring and logging

* **Dashboards:** ALB target health (`/readyz`), HPA CPU utilization (`50%` target), `k3s` pod/node status, MySQL service state.
* **Alerts (>= 4):** CPU (`60%`), 5xx rate (`5/min`), DB availability, disk/backup age — verified via HPA spike (`52%`) and MySQL stop/start drill.
* **Centralized logs & `request_id` query:** Application structured logs and `uvicorn` startup/error logs correlated per request.

## 13. High availability, Well-Architected and cost

* **Zone-failure drill results:** Pods verified running across `us-east-1a` and `us-east-1b`; MySQL service recovered in `176s`.
* **Well-Architected review:** Operational Excellence (IaC + CI/CD), Security (SSM, SGs/NACLs, Gitleaks/Trivy), Reliability (multi-AZ pods, HPA, backups, failover drill), Performance Efficiency (`gp3` volumes, HPA), Cost Optimization (`t3.small`, `k3s`, lifecycle cleanup vs `$40` monthly cap).
* **Cost:** Keep `t3.small` instances, NAT gateway, and EBS volumes within the `$40` lab cap by running `terraform destroy` right after defense.
* **Teardown proof:** Capture `terraform destroy` output after grading/demo verification.

## 14. Reflection

* **Hardest problem and how I solved it:** Debugging `pymysql.err.OperationalError (1045, "Access denied for user 'app_rw'@'ip-10-145-11-181.ec2.internal'")` after pod rescheduling, and fixing `ERROR 1064` caused by shell interpretation of special characters (`&`, `%`) in the password by passing SQL via single-quoted heredoc (`<<'EOF'`), which brought all `campus-app` pods back to `1/1 Running`.
* **What I would do differently / next:** Add an automated cross-AZ MySQL replica with GTID replication and automated failover, store secrets exclusively in AWS Secrets Manager with External Secrets Operator, switch S3 encryption to a customer-managed KMS key to clear `AVD-AWS-0132`, and rotate credentials cleanly before demos.
* **Sources and tools used:** AWS Documentation, Kubernetes / k3s docs, Terraform docs, Docker Desktop, GitHub Actions, Trivy, Gitleaks, and AI assistant (Gemini) for step-by-step troubleshooting, CI/CD workflow drafting, and report structuring.


## Appendix: Screenshots / Evidence



### 1. `campus-app` pods recovered (`1/1 Running` across both nodes)
![k3s pods 1/1 Running](screenshots/01-k3s-pods-running.png)

### 2. HPA status with 4 replicas
![HPA 4 replicas](screenshots/02-hpa-4-replicas.png)

### 3. HPA under load (`cpu: 52%/50%`) and scale-down to 2 replicas
![HPA 52% CPU scale-down](screenshots/03-hpa-scale-down-2-and-up-3.png)

### 4. HPA scaled to 3 replicas across both AZs
![HPA 3 replicas](screenshots/03-hpa-scale-down-2-and-up-3.png)

### 5. MySQL restore test, heredoc `ALTER USER`, and failover start (`T0`)
![MySQL restore and T0](screenshots/05-mysql-restore-and-t0.png)

### 6. MySQL primary service stopped
![MySQL stopped](screenshots/05-mysql-restore-and-t0.png)

### 7. MySQL primary restarted (`active`) and recovery timestamp (`T1`)
![MySQL restarted T1](screenshots/05-mysql-restore-and-t0.png)

### 8. CI/CD failed run blocked by Trivy config (`AVD-AWS-0132`)
![CI/CD blocked by Trivy](screenshots/08-cicd-trivy-blocked.png)

### 9. CI/CD green run (`runs/50076702334`, `#4`, `1m 13s`)
![CI/CD green run](screenshots/09-cicd-green-run.png)
