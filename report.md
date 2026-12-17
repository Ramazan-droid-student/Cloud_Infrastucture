# CSS4005 Final Project Report

## 0. Cover

| Field | Value |
| :--- | :--- |
| **Student** | Tolenbai Ramazan, `[S23069723]` |
| **Course / stream** | `[CSS4005-ENG-1 / ENG-2]` |
| **Track** | AWS (`[own account / Learner Lab]`) |
| **Region / zones** | `us-east-1`, zones `us-east-1a`, `us-east-1b` |
| **Repository** | `https://github.com/[you]/[repo]` (public) |
| **Demo video (if torn down)** | `[link]` |
| **Submission date** | `2026-12-17` |

## 1. Variant applied

| Field | My value | Where it is applied (file / screenshot) |
| :--- | :--- | :--- |
| **theme** | `charity-donations` | `APP_NAME`, home page via ALB (`charity-donations`) |
| **resource_prefix** | `ci-ramazan-tolenbai-6926` | Names of all AWS resources (`ci-ramazan-tolenbai-6926-k3s-server`, `ci-ramazan-tolenbai-6926-mysql-primary`, `ci-ramazan-tolenbai-6926-alb-...`, `ci-ramazan-tolenbai-6926-app:v1`) |
| **vpc_cidr** | `10.145.0.0/16` | VPC `vpc-0663109f9a7c9cfda` and subnets (`10.145.11.x`, `10.145.12.x`, `10.145.21.x`) |
| **traffic_pattern** | `[steady / spiky / scheduled-peaks]` | `[scaling policies, load test]` |
| **rpo** | `[15 min / 1 h / 4 h]` | `[backup / snapshot schedule, replication]` |
| **rto** | `[30 min / 1 h / 4 h]` | `[restore + failover drill timings]` |
| **monthly_budget_usd** | `[15 / 25 / 40]` | `[budget alert / lab spend]` |
| **db_engine** | `mysql` | Self-hosted `ci-ramazan-tolenbai-6926-mysql-primary` (`10.145.21.79`) `[+ replica]` |
| **clickhouse_required** | `[yes / no]` | `[ClickHouse node or "no"]` |
| **cluster** | `k3s` on EC2 nodes | `ip-10-145-11-181` (`k3s-server`), `ip-10-145-12-186` (worker) |
| **hpa_cpu_target** | `50` | `horizontalpodautoscaler.autoscaling/campus-app-hpa` (`cpu: 4%/50%`) |
| **password_min_length** | `[12-16]` | `[DB policy, app checker, CI test]` |
| **password_require_symbol** | `[yes / no]` | `[same]` |
| **alert_cpu_pct** | `[60 / 70 / 80]` | `[CPU alarm]` |
| **alert_5xx_per_min** | `[5 / 10 / 20]` | `[5xx alarm]` |
| **backup_retention_days** | `[7 / 14 / 30]` | `[snapshot + logical backup retention]` |

## 2. Architecture

### 2.1 Diagram

`[Insert your architecture diagram with zones us-east-1a / us-east-1b, subnets with CIDRs, ALB, k3s cluster nodes, MySQL primary/replica, NAT, S3 bucket, ECR registry, SSM Parameter Store, monitoring, and CI/CD.]`

### 2.2 Shared responsibility

* **AWS responsibility (Security *of* the Cloud):** physical security of data centers, EC2 hardware, VPC networking infrastructure, and managed services (ALB, S3, ECR, SSM Parameter Store).
* **My responsibility (Security *in* the Cloud):** Ubuntu OS configuration on EC2, k3s cluster setup and updates, Security Groups and NACL rules, S3 encryption and access policies, IAM roles, and **full administration of self-hosted MySQL** (installation, patching, replication, password policy, backups, restore, and failover), which would otherwise be handled by the provider in RDS.

### 2.3 Architecture Decision Records (≥ 4)

1. **ADR-001: k3s on EC2 instead of Amazon EKS**
   * *Context:* A resilient Kubernetes cluster across 2 availability zones is required within a strict budget.
   * *Decision:* Use self-managed `k3s` on EC2 (`t3.small`).
   * *Alternatives considered:* Amazon EKS (high fixed control plane cost).
   * *Consequences:* Lower cost and full control over the cluster, at the expense of managing node updates and operations manually.

2. **ADR-002: AWS SSM Parameter Store SecureString for secrets**
   * *Context:* Storing `SECRET_KEY`, `DB_APP_RW_PASSWORD`, and connection parameters outside the repository and user data.
   * *Decision:* Use SSM Parameter Store SecureString (`/ci-ramazan-tolenbai-6926/...`) injected into Kubernetes Secrets at deploy time.
   * *Alternatives considered:* AWS Secrets Manager (additional cost/restrictions in lab environments).
   * *Consequences:* Secure secret storage with no secrets committed to git and minimal cost.

3. **ADR-003: Single NAT Gateway vs NAT Gateway per AZ**
   * *Context:* Outbound internet access is needed for private nodes (ECR image pulls, OS updates) while staying within the monthly budget.
   * *Decision:* `[Specify your choice: 1 NAT Gateway to save cost or 2 NAT Gateways for full AZ resilience]`.
   * *Alternatives considered:* `[The other option]`.
   * *Consequences:* `[Trade-off between cost and availability]`.

4. **ADR-004: Self-hosted MySQL Primary (+ Replica) on EC2 in DB subnets**
   * *Context:* Project requirements prohibit using RDS/Cloud SQL and running the database inside Kubernetes.
   * *Decision:* Deploy MySQL on dedicated EC2 instances in private DB subnets, accessible via `mysql+pymysql` only from the cluster subnet.
   * *Alternatives considered:* RDS for MySQL, StatefulSet inside k3s.
   * *Consequences:* Full control over privileges, disks, and replication, with higher operational effort for backups and failover.

## 3. Networking

### Subnet plan table

| Tier | Zone | Subnet / CIDR | Route table |
| :--- | :--- | :--- | :--- |
| Public | `us-east-1a` | `[CIDR]` | `[IGW]` |
| Public | `us-east-1b` | `[CIDR]` | `[IGW]` |
| App (private) | `us-east-1a` | `subnet-006618663d09e372d` (`10.145.11.x`) | `[NAT]` |
| App (private) | `us-east-1b` | `10.145.12.x` | `[NAT]` |
| DB (private) | `us-east-1a` | `10.145.21.x` | `[local / no IGW]` |
| DB (private) | `us-east-1b` | `[CIDR]` | `[local / no IGW]` |

### Security groups / firewall rules table

| Resource SG | Rule / Direction | Source | Port / Protocol | Justification |
| :--- | :--- | :--- | :--- | :--- |
| ALB SG | Inbound | `0.0.0.0/0` | `80/TCP` (`443/TCP`) | Incoming HTTP/HTTPS traffic |
| k3s Nodes SG | Inbound | ALB SG | `30080/TCP` | Traffic from ALB to `campus-app` NodePort service |
| MySQL DB SG | Inbound | k3s Nodes SG | `3306/TCP` | Application access to the database |

### Second layer (NACL)

`[Describe NACL rules for the DB subnets.]`

### Evidence

* `[Insert screenshot/output proving port 3306 is unreachable from the internet and from the public tier.]`

## 4. Compute, Linux and the Kubernetes cluster

* **Compute:** `t3.small` instances running Ubuntu 22.04 LTS (`ami-073377883967f9a10`):
  * `ci-ramazan-tolenbai-6926-k3s-server` (`i-086108f964ff7dedf`, `ip-10-145-11-181`, `us-east-1a`)
  * worker node (`ip-10-145-12-186`, `us-east-1b`)
  * `ci-ramazan-tolenbai-6926-mysql-primary` (`i-09e7f0ab44279faa8`, `10.145.21.79`)
* **Remote access:** bastion-less access via **AWS SSM Session Manager** (no public SSH).
* **Hardening:** `[Insert ss -tulpn and systemctl status outputs on a k3s node and DB server.]`
* **Workload (`campus-app`):**
  * Image: `102171546181.dkr.ecr.us-east-1.amazonaws.com/ci-ramazan-tolenbai-6926-app:v1`
  * Probes: `livenessProbe` on `:8000/healthz`, `readinessProbe` on `:8000/readyz`
  * Requests: `cpu: 100m`, `memory: 128Mi`
  * Zone spreading: `Topology Spread Constraints: topology.kubernetes.io/zone:ScheduleAnyway when max skew 1 is exceeded`
  * ConfigMap: `campus-app-config` (`8` keys, including `APP_OWNER: Tolenbai Ramazan`, `APP_VERSION: v1`)
  * Secrets: `campus-app-secrets` (`SECRET_KEY`, `DB_PASSWORD`, `DB_URL`), `ecr-cred` (`kubernetes.io/dockerconfigjson`)
* **Cluster evidence (`kubectl get pods -l app=campus-app -o wide`):**
  ```text
  NAME                          READY   STATUS    RESTARTS   AGE     IP          NODE
  campus-app-5468694745-lw8h9   1/1     Running   0          6m12s   10.42.1.6   ip-10-145-12-186
  campus-app-5468694745-xb2p9   1/1     Running   0          6m24s   10.42.3.6   ip-10-145-11-181
  ```
* **HPA (`kubectl get all,hpa,cm,secret`):**
  ```text
  horizontalpodautoscaler.autoscaling/campus-app-hpa   Deployment/campus-app   cpu: 4%/50%   2   6   2   32m
  ```
* **Rolling update + rollback evidence:** `[Insert kubectl rollout history deployment campus-app output and rollback demonstration.]`
* **Node / zone failure drill:** `[Describe node stop/drain steps, pod rescheduling, and user-visible impact.]`

## 5. Load balancing and auto scaling

* **ALB DNS:** `ci-ramazan-tolenbai-6926-alb-1137682980.us-east-1.elb.amazonaws.com`
* **Health check:** `/readyz` → `HTTP/1.1 200 OK`:
  ```json
  {"ready":true,"checks":{"db":true,"storage":true}}
  ```
* **Target path:** ALB → Target Group → Service `campus-app` (`NodePort 8000:30080/TCP`) → Pods.
* **Load balancing verification (`curl.exe` loop, 10 requests):**
  * Requests were distributed across **both** pods: `campus-app-5468694745-lw8h9` (8 requests) and `campus-app-5468694745-xb2p9` (2 requests).
  * Both responses display `Owner: Tolenbai Ramazan` and `Version v1`.
* **Load test & scaling graphs:** `[Insert k6/hey/ab/locust load test results and graphs.]`
* **Self-healing demo:** `[Insert evidence of recovery after killing a pod / terminating a node.]`
* **HTTPS:** `[Describe certificate approach: ACM or self-signed.]`

## 6. Storage

* **S3 bucket:** `[Insert bucket name with prefix, versioning settings, lifecycle JSON, Block Public Access, and encryption.]`
* **Presigned URL:** `[Insert evidence of a presigned URL working and expiring.]`
* **DB data disk & snapshots:** `[Insert details of the separate EBS disk for MySQL, encryption, and snapshot schedule.]`

## 7. Self-hosted database

* **Engine & placement:** MySQL on `ci-ramazan-tolenbai-6926-mysql-primary` (`10.145.21.79`, `i-09e7f0ab44279faa8`). `[Add replica placement and replication lag evidence.]`
* **Access & roles:** The `app_rw` user is configured for the cluster subnet (`10.145.%`) with privileges on the `campus` database. `[Add evidence of a denied action for app_rw and app_ro.]`
* **Password policy:** `[Insert validate_password configuration and example of a weak password being rejected.]`
* **Backups, restore test & failover drill:** `[Add mysqldump to S3 schedule, restore duration vs RTO, and failover drill results.]`
* **Self-hosted vs managed (RDS):**

| Aspect | Self-hosted MySQL (EC2) | Amazon RDS |
| :--- | :--- | :--- |
| **Backups** | Managed manually (DLM + `mysqldump` to S3) | Automated backups and point-in-time recovery |
| **Patching** | Manual OS and MySQL updates | Automated maintenance windows |
| **Failover** | Manual or scripted replica promotion | Automated Multi-AZ failover |
| **Cost** | Lower on small fixed instances | Higher due to managed service and HA overhead |
| **Effort** | High operational effort | Minimal operational effort |

## 8. Identity and secrets

* **IAM role:** k3s nodes use `ci-ramazan-tolenbai-6926-k3s-role` (access to ECR, SSM Parameter Store, and S3 without access keys on servers).
* **Least-privilege review:** During setup, it was confirmed that the node role does not have overly broad permissions such as `ec2:DescribeInstances` or `elasticloadbalancing:DescribeLoadBalancers` (`UnauthorizedOperation` / `AccessDenied`).
* **Least-privilege policy JSON (target for production):**
  `[Attach JSON policy granting access only to /ci-ramazan-tolenbai-6926/* in SSM, the specific ECR repository, and the specific S3 bucket.]`
* **Secrets management:** `SECRET_KEY`, `DB_PASSWORD`, and `DB_URL` are created from AWS SSM Parameter Store SecureString into `campus-app-secrets`. No secrets are committed to git.
* **Rotation plan:** `[Describe zero-downtime password rotation plan for app_rw.]`

## 9. Containers and CI/CD

* **Image:** `102171546181.dkr.ecr.us-east-1.amazonaws.com/ci-ramazan-tolenbai-6926-app:v1` (`116,400,727` bytes).
* **Pipeline stages:** `[Insert screenshots of a green GitHub Actions run and a failed run blocked by a check.]`
* **Deploy & rollback:** `[Insert deployment and rollback output.]`
* **CI authentication:** `[Describe how CI authenticates to AWS and why.]`

## 10. Security checks

| Check | Tool | Finding | Severity | Status (fixed / accepted + why) |
| :--- | :--- | :--- | :--- | :--- |
| Secret scan | `gitleaks` | `[...]` | `[...]` | `[...]` |
| Image scan | `Trivy` / ECR | `[...]` | `[...]` | `[...]` |
| IaC scan | `Trivy config` / `tfsec` / `Checkov` | `[...]` | `[...]` | `[...]` |
| Password policy | DB + app + CI test | `[...]` | `[...]` | `[...]` |
| Network review | manual | DB access restricted to `10.145.%` | Info | Fixed |
| Storage review | manual | `[...]` | `[...]` | `[...]` |
| IAM review | manual | No access keys; `DescribeInstances` denied | Info | Verified |
| TLS | manual | `[...]` | `[...]` | `[...]` |

## 11. Infrastructure as Code

* **Module structure:** `[Insert Terraform directory tree.]`
* **State backend:** `[Describe tfstate storage and protection.]`
* **CI checks:** `[Confirm terraform fmt -check and terraform validate.]`
* **Reproducibility:** `[Record timing for terraform destroy -> terraform apply.]`

## 12. Monitoring and logging

* **Dashboards:** `[Screenshots of ALB, app RED from /metrics, node CPU/RAM, pods/HPA, and DB dashboards.]`
* **Alerts (≥ 4):** `[List thresholds and attach screenshot of one alert firing and resolving.]`
* **Centralized logs & `request_id` trace:** `[Insert saved query following one request_id.]`

## 13. High availability, Well-Architected and cost

* **Zone-failure drill:** `[Results and user-visible impact.]`
* **Well-Architected review:**
  * *Operational Excellence:* `[...]`
  * *Security:* `[...]`
  * *Reliability:* `[...]`
  * *Performance Efficiency:* `[...]`
  * *Cost Optimization:* `[...]`
  * *Sustainability:* `[...]`
* **Cost:** `[Pricing Calculator 24/7 monthly estimate, actual spend, budget alert, and ≥ 3 optimizations.]`
* **Teardown proof:** `[Screenshot after terraform destroy.]`

## 14. Reflection

* **Hardest problem and how I solved it:** During the initial k3s deployment, three issues occurred sequentially: `ImagePullBackOff` due to missing ECR authentication (resolved by creating `ecr-cred`), `CONFIG ERROR: DB_URL is required` (resolved by adding `DB_URL` with `mysql+pymysql` into `campus-app-secrets` from SSM Parameter Store), and MySQL Error `1130 Host is not allowed` (resolved by granting `app_rw@'10.145.%'` privileges on `mysql-primary`).
* **What I would do differently / next:** move TLS to a valid ACM certificate with a custom domain, automate replication lag monitoring and backups, and fully automate manifest deployment via CI/CD.
* **Sources and tools used:** AWS Documentation, k3s Documentation, template repository `weeebdev-edu/css4005-final-project`, AI assistant Gemini (used for diagnosing Kubernetes/MySQL logs and structuring the report).