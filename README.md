# Charity Donations — Cloud Infrastructure & k3s Deployment on AWS

**Author:** Tolenbai Ramazan  
**Version:** `v1`  
**Region:** `us-east-1`

Веб-приложение `campus-app` (`charity-donations`), развёрнутое в отказоустойчивом кластере **k3s** на AWS с балансировкой трафика через **Application Load Balancer (ALB)**, хранилищем образов **Amazon ECR**, базой данных **MySQL Primary** и объектным хранилищем **Amazon S3**.

## Архитектура

- **Compute & Orchestration:** k3s cluster на EC2 (`k3s-server` и worker-нода в разных зонах доступности: `us-east-1a` и `us-east-1b`).
- **Load Balancing:** AWS Application Load Balancer (ALB) → Target Group → NodePort `30080`.
- **Container Registry:** Amazon ECR (`ci-ramazan-tolenbai-6926-app:v1`).
- **Database:** MySQL Primary на отдельном EC2-инстансе в приватной подсети (`10.145.21.x`), доступ ограничен подсетью VPC (`10.145.%`).
- **Storage:** Amazon S3 для хранения загружаемых файлов (доступ через IAM-роль инстансов).
- **Autoscaling:** HorizontalPodAutoscaler (`campus-app-hpa`) — масштабирование от `2` до `6` реплик при достижении `50%` CPU.
- **Configuration & Secrets:** Kubernetes `ConfigMap` (`campus-app-config`), `Secret` (`campus-app-secrets`, `ecr-cred`) и AWS SSM Parameter Store.

## Структура Kubernetes-ресурсов

| Ресурс | Имя | Назначение |
| :--- | :--- | :--- |
| **Deployment** | `campus-app` | 2 реплики приложения, распределённые по разным нодам |
| **Service** | `campus-app` | `NodePort` (`8000:30080/TCP`) |
| **HPA** | `campus-app-hpa` | Автомасштабирование `2–6` подов (`cpu: 50%`) |
| **ConfigMap** | `campus-app-config` | `APP_OWNER`, `APP_VERSION` и параметры приложения |
| **Secret** | `campus-app-secrets` | `DB_URL`, `DB_PASSWORD`, `SECRET_KEY` |
| **Secret** | `ecr-cred` | Авторизация `dockerconfigjson` для загрузки образов из ECR |

## Проверка работоспособности

### 1. Health & Readiness Checks
Эндпоинт `/readyz` проверяет подключение к базе данных и S3:
```bash
curl http://ci-ramazan-tolenbai-6926-alb-1137682980.us-east-1.elb.amazonaws.com/readyz
{"ready":true,"checks":{"db":true,"storage":true}}

$ kubectl get all,hpa,cm,secret
NAME                              READY   STATUS    RESTARTS   AGE
pod/campus-app-5468694745-lw8h9   1/1     Running   0          7m41s
pod/campus-app-5468694745-xb2p9   1/1     Running   0          7m53s

NAME                 TYPE        CLUSTER-IP     EXTERNAL-IP   PORT(S)          AGE
service/campus-app   NodePort    10.43.119.45   <none>        8000:30080/TCP   33m
service/kubernetes   ClusterIP   10.43.0.1      <none>        443/TCP          56m

NAME                         READY   UP-TO-DATE   AVAILABLE   AGE
deployment.apps/campus-app   2/2     2            2           33m

NAME                                    DESIRED   CURRENT   READY   AGE
replicaset.apps/campus-app-5468694745   2         2         2       7m53s
replicaset.apps/campus-app-55c9974b77   0         0         0       20m
replicaset.apps/campus-app-55fb57f7bd   0         0         0       33m
replicaset.apps/campus-app-665b69489b   0         0         0       14m
replicaset.apps/campus-app-6c4f7865bf   0         0         0       31m

NAME                                                 REFERENCE               TARGETS       MINPODS   MAXPODS   REPLICAS   AGE
horizontalpodautoscaler.autoscaling/campus-app-hpa   Deployment/campus-app   cpu: 4%/50%   2         6         2          32m

NAME                          DATA   AGE
configmap/campus-app-config   8      33m
configmap/kube-root-ca.crt    1      56m

NAME                        TYPE                             DATA   AGE
secret/campus-app-secrets   Opaque                           3      44m
secret/ecr-cred             kubernetes.io/dockerconfigjson   1      31m