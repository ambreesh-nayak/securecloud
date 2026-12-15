# Disaster recovery | SecureCloud

**Strategy: backup and restore, with manual failover.** Primary: `ap-south-1` (Mumbai). Recovery-region example: `ap-south-2` (Hyderabad); confirm region access, quotas and availability first. The lab keeps no second EKS cluster running. Nothing here automatically provisions AWS, edits DNS, or activates Datadog.

| What failed? | What to do | Lab objective, not a measured SLA |
|---|---|---|
| A release fails but the region is healthy | Restore the last known-good image digest and Helm values; verify health | Restore within 15 minutes |
| The AWS region is unavailable | Rebuild EKS in the recovery region, deploy the known-good release, validate, then switch the internal endpoint | Restore within 2 hours, contingent on a timed drill |
| A pod or worker disappears | Let Kubernetes replace it; check healthy pods in both AZs | Measure separately; this is availability, not regional DR |

**RPO:** the sample app is stateless. Its recoverable point is the last approved release for which Git revision, manifest, configuration and image digest are all available in the recovery location. Aim to record and verify a recoverable release within 24 hours of release approval. No database, persistent-volume, or customer-data recovery is claimed.

## Prepare before a failure

1. Record the Git commit, chart and values versions, approved image digest, both ECR URIs, and test endpoint for every release. Keep known-good release evidence somewhere accessible during a primary-region outage.
2. Configure narrowly scoped [ECR cross-region replication](https://docs.aws.amazon.com/AmazonECR/latest/userguide/replication.html) for the app repository. Verify the exact approved digest in the recovery registry before declaring it recoverable. Verify required signatures and attestations separately, or copy and verify them using your approved release process. For artifacts already in ECR, check the supported [backfill](https://docs.aws.amazon.com/AmazonECR/latest/userguide/replication-backfill.html) or explicitly copy and re-verify them.
3. Use a versioned, encrypted Terraform state bucket with public access blocked. Keep a protected, access-tested backup in the recovery region and retain the necessary KMS permissions separately if using KMS. The secondary environment must use its **own backend/state key** and **its own non-overlapping VPC CIDR**; never point its Terraform apply at the primary state. Treat a replica of primary state as backup evidence, not the live secondary backend. Use the recovery example in `terraform/dr.tfvars.example` and the separate key in `terraform/backend-dr.hcl.example`. Review and change the CIDR if it conflicts with any connected network. ECR replicates to the source-named repository; use that replicated repository URI for deployment rather than assuming it matches the recovery Terraform stack’s ECR output.
4. Predefine recovery network access, IAM/OIDC, a separate target identity, regional quotas, and required secrets. Restore secrets through the approved secret manager/Kubernetes Secret process, never from Git or the published ZIP. Plan how internal clients reach the recovery VPC and who can change private DNS. Do not assume a public DNS health checker can probe the internal ALB.
5. Keep the AWS Load Balancer Controller, Metrics Server and any approved Datadog settings documented and versioned. Arrange for a private synthetic probe that can reach the recovery endpoint.

## Drill A: recover from a bad release

On a disposable cluster, record the known-good deployment and chart values. Install a new revision only in your sandbox. For Argo CD, revert the bad deployment values in Git and sync; an imperative Helm rollback alone can be overwritten by reconciliation. For a Helm-managed sandbox without GitOps, run:

```bash
kubectl config current-context
helm -n securecloud history securecloud
helm -n securecloud rollback securecloud <known-good-revision> --wait --timeout 5m
kubectl -n securecloud rollout status deployment/securecloud --timeout=180s
```

Verify the running digest and hit the readiness and real API endpoints. Record time from the failure trigger until both checks pass.

## Drill B: regional rebuild and manual failover

1. Start the recovery timer. From a recovery-accessible workstation, retrieve the approved Git revision and verified standby-region image digest. Don't depend on access to primary-region APIs during the exercise.
2. Select the recovery account and region; verify both. Initialize the independent recovery backend. Review a Terraform plan for the separate VPC and managed nodes; apply only in the approved sandbox with cost controls. Install Metrics Server and the AWS Load Balancer Controller.
3. Deploy the reviewed Helm release with the internal ingress and recovery-region image by digest. Recreate required secrets and, if authorized, enable the recovery Datadog configuration. Check Deployment readiness, HPA metrics, healthy ALB targets, and the real API from inside a network that can reach this VPC.
4. For the drill, use a temporary **private** hostname and test client routing. In an incident, an authorized operator repoints the actual private DNS record after independent health checks; record DNS propagation and time to successful client requests. No automatic failover is configured.
5. Record commit, digest, state backup age, timings, verification and gaps. Compare results with the lab targets before calling them met. In a drill, delete the Helm release and wait for the ALB to disappear before tearing down the recovery Terraform stack. Preserve approved backup artifacts; check for remaining AWS costs.

**Future stateful components:** define data-specific RPO/RTO before adding them. Plan database point-in-time restore or cross-region replicas and PV restore (for example, Velero plus provider snapshots where supported). Test an isolated restore and application-level consistency before relying on it. Infrastructure recovery alone does not recover application data.

