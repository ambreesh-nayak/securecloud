# SecureCloud hands-on lab

```mermaid
flowchart LR
  G[GitHub Actions] --> M[Maven test]
  M --> D[Build Docker image]
  D --> T[Trivy image gate]
  T -. optional .-> E[Amazon ECR]
  E -. optional .-> K[EKS pods]
  A[Internal AWS ALB] --> K
  H[CPU HPA] --> K
  K --> DD[Optional Datadog Agent: metrics and logs]
```

Treat this as a lab, not production experience. The default CI path does not provision AWS or send data to Datadog.

## 1. Test and scan locally

Prerequisites: Java 21, Maven, Docker and Trivy. From the project folder:

```bash
mvn -B -f app/pom.xml clean verify
docker build -t securecloud:local .
trivy image --severity HIGH,CRITICAL --ignore-unfixed --exit-code 1 securecloud:local
docker run --rm -p 127.0.0.1:8080:8080 securecloud:local
```

From another terminal, check `curl -fsS http://localhost:8080/actuator/health` and `curl -fsS http://localhost:8080/api/v1/info`. Stop the container before using that port again. If Trivy blocks the build, review the finding and try a patched dependency or base image; don't remove the gate.

## 2. Run the Kubernetes lab at no AWS cost

Install Kind, kubectl, and Helm first. The first local deploy disables the CPU HPA so that the app can be run without a metrics source.

```bash
kind create cluster --name securecloud
kind load docker-image securecloud:local --name securecloud
helm upgrade --install securecloud deploy/helm/securecloud --namespace securecloud --create-namespace --set autoscaling.enabled=false
kubectl -n securecloud rollout status deploy/securecloud --timeout=180s
kubectl -n securecloud port-forward svc/securecloud 8080:80
```

Check `/api/v1/info` and `/actuator/prometheus` through that port. Use `kind delete cluster --name securecloud` to clean up.

## 3. Terraform, load balancing and autoscaling on AWS (optional, billable)

Read the Terraform and AWS prerequisites in the [project README](../README.md). Use a sandbox AWS account, set a budget alert first, and inspect the Terraform plan before applying. EKS, NAT gateways, nodes, and the ALB can incur charges even when idle.

1. Provision the VPC, private worker nodes, EKS and ECR with Terraform. Install the [AWS Load Balancer Controller](https://docs.aws.amazon.com/eks/latest/best-practices/load-balancing.html) and [Metrics Server](https://docs.aws.amazon.com/eks/latest/userguide/metrics-server.html). Create the `alb` IngressClass if not supplied by your controller setup.
2. Scan and push an image to your ECR repository. Export your actual repository and image digest as `ECR_REPOSITORY_URI` and `IMAGE_DIGEST` (the latter starts with `sha256:`). Do not put credentials in Helm files.
3. Deploy from the project folder:

```bash
helm upgrade --install securecloud deploy/helm/securecloud \
  --namespace securecloud --create-namespace \
  -f deploy/helm/securecloud/values-eks.yaml \
  --set-string image.repository="${ECR_REPOSITORY_URI:?Set the ECR URI}" \
  --set-string image.digest="${IMAGE_DIGEST:?Set the image digest}"
kubectl -n securecloud get ingress,hpa,pods
kubectl -n securecloud top pods
```

The ALB is **internal** and forwards directly to pod IPs; verify it from a host that can reach the VPC. For a public variant, use TLS, least-open access, and exclude management endpoints from public routing first. Generate traffic only against your own lab, then watch the CPU HPA scale from two up to five replicas. HPA scales **pods**; the Terraform node-group limits do not install a node autoscaler. If pods remain pending, verify node capacity before adding a dedicated node autoscaler.

Delete the Helm release first and wait for the AWS controller to remove the ALB. Then follow the Terraform teardown steps. Immutable ECR images may need to be removed explicitly before destroying the repository. Review remaining resources and bills after cleanup.

## Disaster recovery exercise

Follow the [rollback and regional rebuild runbook](DISASTER-RECOVERY.md). The recovery region is optional and not provisioned by CI.

## Datadog (optional)

Install the Agent with [Datadog's Kubernetes Helm guide](https://docs.datadoghq.com/containers/kubernetes/installation/), using `monitoring/datadog/values.yaml`. Create a Kubernetes Secret named `datadog-secret` in the **Agent's namespace** with a key named `api-key`; do not paste the API key into this repository or commit an exported Secret. Set the correct Datadog site and a unique cluster name. Install the chart only after the Secret exists and you have reviewed billing and data collection:

```bash
helm repo add datadog https://helm.datadoghq.com
helm repo update
helm upgrade --install datadog-agent datadog/datadog \
  --namespace datadog --create-namespace \
  -f monitoring/datadog/values.yaml
kubectl -n datadog get pods
```

Wait for the Agent and Cluster Agent to be ready. Confirm the Secret was created in the `datadog` namespace, not the application namespace.

Add `-f deploy/helm/securecloud/values-datadog.yaml` to the application's Helm command (after the EKS overlay if using AWS). The Agent's [OpenMetrics Autodiscovery](https://docs.datadoghq.com/containers/kubernetes/prometheus/) collects the app's Actuator metrics and the log annotation collects its container logs. In Datadog, look for `securecloud.*` metrics and `service:securecloud` logs after you call the endpoint several times. Check ingestion and billing in your own account; neither is exercised by CI. Keep traces disabled unless you explicitly add tracing and review what data leaves the cluster.

### Portfolio evidence to capture yourself

Save the passing Maven/CI and Trivy output, the HPA before and after load, and an anonymized Datadog screenshot. Do not share API keys, account IDs, cluster endpoints or private logs in recruiter material.
