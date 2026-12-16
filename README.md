# SecureCloud | Three-tier Java DevSecOps lab

A hands-on DevOps lab for a Spring Boot service: build and scan a container, deploy to Kubernetes, then observe health and scaling. AWS and Datadog are optional exercises, not live deployments. Helm lint and rendering passed. In the original portfolio CI run, Maven tests and the image build passed, while Trivy and Checkov blocked the release. Local Kind, cloud and recovery drills have not been verified.

[Disaster recovery runbook](docs/DISASTER-RECOVERY.md) · [Architecture diagram with recovery](docs/diagrams/SecureCloud-Architecture-DR.svg)

**Start here:** [Hands-on lab guide](docs/LAB.md) · [CI workflow](.github/workflows/securecloud-lab.yml) · [Datadog setup](docs/LAB.md#datadog-optional)

## Run the three tiers locally

Use Docker with Compose v2, Bash, OpenSSL, curl and Python 3. No AWS account required.

```bash
bash scripts/inventory-lab.sh up
# In your browser: http://127.0.0.1:8080/
bash scripts/smoke-inventory.sh
bash scripts/inventory-lab.sh down
```

| Tier | Component | What it does |
|---|---|---|
| Presentation | Non-root NGINX + static dashboard | Serves the UI and proxies one read-only API route |
| Application | Spring Boot | Queries the synthetic service inventory with bounded timeouts |
| Data | PostgreSQL | Keeps seeded inventory in a named volume; the application role can only read the inventory table |

Only the presentation port is bound to the host, on loopback. PostgreSQL is on its own internal Docker network; NGINX is not attached to it. The reverse proxy does not route Actuator endpoints. Use synthetic data only. This local path uses Docker network isolation, not PostgreSQL TLS or app authentication. Do not expose it to the internet.

The startup script creates an ignored `.lab-env` (mode 600) with disposable passwords. Keep it alongside the local volume: PostgreSQL initializes passwords once. Normal shutdown preserves data; **to intentionally delete only this disposable lab volume** run `docker compose --env-file .lab-env down --volumes` before removing the environment file.

The existing AWS/EKS, Helm, and disaster recovery sections below cover the **API-only deployment path**. The local three-tier setup does not provision AWS, attach a production database, or validate an EKS rollout.

## Architecture

1. **Active GitHub Actions CI:** Maven tests, a non-root Docker image build, a Trivy gate for fixable high and critical findings, and a container smoke test. The original portfolio’s separate security workflow also ran repository-wide Checkov and secret checks.
2. **Optional AWS publish:** The standalone workflow templates illustrate CodeQL, an SBOM, AWS OIDC, publishing to ECR, and Cosign signing. This repository does not automatically publish to ECR or deploy to AWS.
3. **Optional Kubernetes runtime:** Helm deploys to a local Kind cluster or to EKS managed nodes in private subnets. The EKS settings add an internal ALB; Metrics Server provides CPU metrics to the pod autoscaler. Optional Datadog configuration collects app metrics and logs independently.
4. **Optional recovery drill:** Restore the last known-good release, or rebuild in a second region and verify the app before manual DNS cutover. Timing targets are untested.

## Repository layout

```text
.
├── app/                         # Spring Boot source and tests
├── deploy/helm/securecloud/     # Helm chart watched by Argo CD
├── argocd/application.yaml      # Argo CD Application
├── terraform/                   # VPC, EKS, ECR, IAM via Terraform modules
├── bootstrap/                   # One-time remote Terraform state bucket
├── docs/standalone-workflows/   # Optional standalone GitHub Actions templates
├── security/                    # Checkov and Trivy policy examples
└── monitoring/                  # Prometheus rules and optional Datadog settings
```

## Prerequisites

- AWS account with permission to create VPC, EKS, EC2, IAM, ECR and S3 resources.
- AWS CLI v2, Terraform >= 1.10, kubectl, Helm, Docker, Java 21, Maven 3.9+, Git.
- GitHub repository created from this source.
- An AWS region with at least two available Availability Zones. Defaults use `ap-south-1`.
- A public DNS name and domain for production ingress (optional for the initial LoadBalancer test).

## 1. Run the application locally

```bash
cd app
mvn test
mvn spring-boot:run
curl http://localhost:8080/actuator/health
curl http://localhost:8080/api/v1/info
```

Build and test the container:

```bash
cd ..
docker build -t securecloud:local .
docker run --rm -p 127.0.0.1:8080:8080 securecloud:local
curl http://localhost:8080/actuator/health
```

## 2. Create the GitHub repository

This step is optional. For the local lab, use the guide above. To try the AWS publish flow in a separate repository, first review the templates in docs/standalone-workflows/ and copy the chosen workflows to .github/workflows/. Keep AWS publish manual and protect the GitHub environment. Then:

```bash
git init
git add .
git commit -m "Initial SecureCloud DevSecOps platform"
git branch -M main
git remote add origin https://github.com/OWNER/REPOSITORY.git
git push -u origin main
```

Replace `OWNER/REPOSITORY` everywhere it appears in the setup instructions.

## 3. Bootstrap Terraform remote state

The S3 backend bucket must exist before Terraform can initialize its backend. Create a globally unique bucket name and edit `bootstrap/state-backend.sh`.

```bash
chmod +x bootstrap/state-backend.sh
AWS_REGION=ap-south-1 ./bootstrap/state-backend.sh YOUR_UNIQUE_STATE_BUCKET
```

The script enables versioning, encryption, public-access blocking and bucket-owner-enforced ownership controls. Keep the bucket in a dedicated platform account in production.

Then copy `terraform/backend.hcl.example` to `terraform/backend.hcl`, set the bucket name and initialize:

```bash
cd terraform
cp backend.hcl.example backend.hcl
# Edit backend.hcl and replace the bucket value.
terraform init -backend-config=backend.hcl
```

Do not commit `backend.hcl` or Terraform state. The `.gitignore` excludes them.

## 4. Configure Terraform

```bash
cp terraform/dev.tfvars.example terraform/dev.tfvars
# Set admin_cidr to YOUR_PUBLIC_IP/32. Do not use 0.0.0.0/0.
terraform fmt -recursive
terraform validate
terraform plan -var-file=dev.tfvars
terraform apply -var-file=dev.tfvars
```

The reference environment uses one NAT Gateway to reduce lab cost. For production, set `single_nat_gateway = false` for AZ-independent egress and assess the additional cost. EKS worker nodes are in private subnets. The EKS API endpoint is public but restricted to `admin_cidr`; use a private endpoint and VPN/bastion/SSM access for stricter production networks.

Retrieve outputs:

```bash
terraform output
aws eks update-kubeconfig --region ap-south-1 --name securecloud-dev
kubectl get nodes -o wide
```

The EKS module grants cluster-creator admin access to the identity running Terraform. If Terraform is run by a CI role, that role receives cluster-admin access in this lab configuration; replace it with least-privilege access for production.

## 5. Configure GitHub OIDC

Create the GitHub OIDC provider in IAM if it does not already exist:

- Provider URL: `https://token.actions.githubusercontent.com`
- Audience: `sts.amazonaws.com`

Create two IAM roles using the policies in `terraform/github-oidc/`:
- `GitHubSecureCloudPlanRole`: read-only Terraform planning permissions (further scope down in production).
- `GitHubSecureCloudPublishRole`: ECR push and Terraform deployment permissions only as required.

For this reference workflow, configure the publish role trust policy with:
`repo:OWNER/REPOSITORY:environment:production`

Use a separate GitHub Environment named `production` with required reviewers for production deployment. Set repository variables:
- `AWS_REGION` = `ap-south-1`
- `ECR_REPOSITORY` = `securecloud-dev-app`
- `EKS_CLUSTER_NAME` = `securecloud-dev`
- `AWS_ROLE_ARN` = ARN of the publish role
- `EKS_DEPLOY_ROLE_ARN` = ARN of a deployment role with narrowly scoped EKS access (if using direct kubectl deployment; this repo uses Argo CD GitOps instead).

The workflow uses OIDC; do not add long-lived AWS access keys as GitHub secrets. The IAM role's trust policy must constrain both `aud` and `sub` claims to this repository and branch/environment.

## 6. Install AWS Load Balancer Controller

The chart includes a Kubernetes Ingress resource. Install the AWS Load Balancer Controller using the official AWS EKS procedure and IRSA or EKS Pod Identity with its dedicated service account role. Do not attach broad permissions to the worker-node role.

High-level steps:
1. Create the controller IAM policy from the current AWS Load Balancer Controller release documentation.
2. Associate the policy with a dedicated service account role.
3. Install the controller Helm chart in `kube-system`.
4. Set the correct cluster name, VPC ID and region.
5. Verify controller pods are healthy.

For a quick lab smoke test without ingress, set `ingress.enabled=false` and use `kubectl port-forward`.

## 7. Install Argo CD and connect GitOps

```bash
kubectl create namespace argocd
kubectl apply -n argocd --server-side --force-conflicts \
  -f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml
kubectl apply -f argocd/application.yaml
```

Edit `argocd/application.yaml` and replace the Git repository URL. For a private repository, configure a read-only repository credential in Argo CD (prefer a GitHub App or deploy key). Do not store credentials in the Application manifest.

Argo CD tracks `deploy/helm/securecloud` on `main`. CI updates `values.yaml` to the immutable image digest; Argo CD syncs the release. To disable automatic production sync, remove `automated` and require a manual approval/sync.

## 8. Validate deployment

```bash
kubectl get applications -n argocd
kubectl get pods -n securecloud
kubectl get svc,ingress -n securecloud
kubectl rollout status deployment/securecloud -n securecloud
kubectl port-forward svc/securecloud 8080:80 -n securecloud
curl http://localhost:8080/actuator/health
```

## 9. Monitoring

The Helm chart exposes Spring Boot Actuator Prometheus metrics at `/actuator/prometheus`. Install `kube-prometheus-stack` using Helm and configure a ServiceMonitor selector that matches the chart labels. Example alert rules are in `monitoring/prometheus/securecloud-rules.yaml`.

For cluster logs and control-plane audit logs, enable EKS control-plane logging and configure CloudWatch retention and access policies. The Terraform cluster module enables API, audit and authenticator logs.

## 10. Security controls and release policy

- Pull requests: compile/test, CodeQL, Gitleaks, Trivy filesystem scan, Checkov, Helm lint.
- Main: repeat tests/scans, build container, Trivy image scan, SBOM, push to ECR, Cosign keyless signature.
- Deployment: Argo CD deploys only the digest committed to Git.
- Runtime: non-root UID, read-only root filesystem, dropped Linux capabilities, seccomp RuntimeDefault, CPU/memory requests and limits, probes.
- Production hardening still required: pinned action SHAs, signed commits, branch protection, required reviewers, private EKS endpoint, WAF/TLS, network policies, admission policies, secrets manager integration, backup/restore tests and vulnerability exception workflow.

Protect `main`: require pull requests, at least one reviewer, and successful `SecureCloud CI` checks (Maven, CodeQL, Gitleaks, Trivy, Checkov and Helm validation). Disable force pushes and restrict who can bypass rules. The `publish.yml` workflow independently repeats the critical security gates before publishing from `main`.

The workflows use action version tags for readability in this training repository. Before production use, pin each third-party action to a reviewed full commit SHA and automate dependency updates.

## 11. Troubleshooting

| Symptom | Commands / checks |
|---|---|
| `ImagePullBackOff` | `kubectl describe pod -n securecloud POD`; verify ECR image URI/digest, node IAM ECR pull permissions and network egress. |
| `CrashLoopBackOff` | `kubectl logs -n securecloud POD --previous`; inspect env/config, JVM memory and readiness/liveness probes. |
| `Pending` pods | `kubectl describe pod`; inspect node capacity, requests/limits, taints, AZ/subnet capacity and autoscaler. |
| EKS `Unauthorized` | `aws sts get-caller-identity`; verify kubeconfig role and EKS access entry / access policy. |
| OIDC `AccessDenied` | Verify `id-token: write`, IAM provider audience, exact `sub` trust condition, role ARN and permission policy. |
| Argo CD `OutOfSync` | `argocd app get securecloud`; check repository URL, branch, path, credentials and Helm rendering. |
| Ingress has no address | Check AWS Load Balancer Controller logs, subnet discovery tags, IAM policy and ingress annotations. |
| Terraform state lock | Confirm no active apply; inspect S3 lock object. Use `terraform force-unlock` only after verifying the lock is stale. |
| Trivy blocks build | Review CVE, fixed version and exploitability; upgrade dependency/base image. Do not blindly suppress findings. |

Useful diagnostics:

```bash
kubectl get events -A --sort-by=.lastTimestamp
kubectl describe nodes
kubectl logs -n argocd deploy/argocd-application-controller
aws eks describe-cluster --name securecloud-dev --region ap-south-1
terraform state list
```

## 12. Rollback

With Argo CD, revert the Git commit that changed the image digest. Argo CD reconciles the previous desired state. For emergency rollback:

```bash
kubectl rollout history deployment/securecloud -n securecloud
kubectl rollout undo deployment/securecloud -n securecloud
```

If Argo CD self-heal is enabled, it may reapply Git's current desired state. Therefore, revert Git as the durable rollback action and use `kubectl rollout undo` only as an emergency measure.

## 13. Cost and cleanup

EKS control plane, EC2 nodes, NAT Gateway, load balancers, EBS and CloudWatch logs incur charges. This is not a free-tier-only project. Use a small node instance type, one NAT Gateway for a short-lived lab, and destroy resources after testing.

```bash
cd terraform
terraform destroy -var-file=dev.tfvars
```

Delete ECR images and the state bucket only after confirming no other workspace/environment uses them and you have retained required state backups. Never delete a shared production state bucket as part of routine cleanup.

## 14. Interview explanation

**Tell me about your project:**  
"I built an enterprise-style DevSecOps platform for a Java Spring Boot application. GitHub Actions runs Maven tests and security checks including CodeQL, Gitleaks, Trivy and Checkov. Terraform provisions AWS networking, EKS and ECR. The workflow authenticates to AWS through OIDC, builds and scans a container, generates an SBOM and signs the image. It then updates the Helm values with the immutable image digest. In the optional cloud design, Argo CD would reconcile the reviewed image digest to EKS; distinguish this from steps actually run. The workload runs as non-root with restricted Linux capabilities and health probes. Prometheus and Grafana provide application and cluster observability."

**Why OIDC?** It exchanges a GitHub-issued identity token for short-lived AWS credentials, avoiding long-lived access keys.

**Why ECR digest instead of a mutable tag?** A digest identifies exact image content and prevents a tag from silently pointing to a different artifact.

**Why Argo CD?** It separates build from deployment, makes Git the desired-state source of truth, detects drift and provides an auditable deployment history.

**Why private worker nodes?** They reduce direct internet exposure; ingress traffic enters through controlled load balancers.

**What is the difference between SAST, SCA and DAST?** SAST analyzes source code, SCA identifies vulnerable or risky dependencies, and DAST tests the running application from the outside.

**What happens if a critical CVE is found?** The configured security gate fails, the image is not promoted, and the dependency/base image is updated or a documented exception is reviewed.

## Official references

- [GitHub Actions OIDC with AWS](https://docs.github.com/en/actions/how-tos/secure-your-work/security-harden-deployments/oidc-in-aws)
- [Amazon EKS architecture](https://docs.aws.amazon.com/eks/latest/userguide/eks-architecture.html)
- [EKS subnet best practices](https://docs.aws.amazon.com/eks/latest/best-practices/subnets.html)
- [Terraform S3 backend and locking](https://developer.hashicorp.com/terraform/language/backend/s3)
- [Argo CD automated sync](https://argo-cd.readthedocs.io/en/stable/user-guide/auto_sync/)
- [Spring Boot system requirements](https://docs.spring.io/spring-boot/system-requirements.html)
