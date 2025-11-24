# AWS Deployment Playbook

This guide walks through automating a production-ready Formance Operator deployment on AWS. It covers infrastructure bootstrap (EKS, networking, ECR, IAM), image build & publication, controller rollout, and stack seeding. The Terraform and shell assets in this directory are designed to integrate cleanly with other AWS services you already run.

## Repository layout

```
deploy/aws/
├── README.md                     # This document
├── scripts/
│   ├── build_and_push.sh         # Compiles the manager and pushes it to ECR/registry
│   └── deploy_operator.sh        # Installs CRDs and deploys the controller
└── terraform/
    ├── main.tf                   # VPC, EKS, ECR, IAM automation
    ├── variables.tf              # Tunable inputs
    └── outputs.tf                # Handy values for subsequent steps
```

## Prerequisites

- Terraform ≥ 1.6 (`brew install terraform` or download from HashiCorp)
- AWS CLI v2 configured with credentials that can create VPC/EKS/ECR/IAM (e.g. `aws configure`)
- kubectl ≥ 1.29 (`brew install kubernetes-cli`)
- Docker + BuildKit (Docker Desktop or equivalent)
- Go ≥ 1.21 (matching repository requirements)
- GNU make, jq, and envsubst (optional but useful)
- For CI/CD: GitHub Actions, GitLab CI, or another runner with the above toolchain available

## Step 1 – Configure Terraform variables

Create `deploy/aws/terraform/terraform.tfvars` (or provide variables via environment) with your desired settings. Minimum example:

```hcl
region                   = "eu-west-2"
profile                  = "default"                   # optional named AWS profile
cluster_name             = "formance-internal"
cluster_version          = "1.31"
node_group_instance_types = ["m6i.large"]
cluster_admin_role_arns  = ["arn:aws:iam::123456789012:role/PlatformTeam"]
operator_managed_policy_arns = [
  "arn:aws:iam::aws:policy/AmazonS3ReadOnlyAccess"
]
tags = {
  Environment = "dev"
  Project     = "formance"
}
```

- `cluster_admin_role_arns`/`cluster_admin_user_arns` are mapped to `system:masters`. Use dedicated roles rather than root credentials.
- Attach whichever AWS managed policies your operator needs (`operator_managed_policy_arns`)—for example Secrets Manager, RDS Data API, etc. For fine-grained control, supply JSON to `operator_inline_policy_json`.

## Step 2 – Provision AWS infrastructure

```
cd deploy/aws/terraform
terraform init
terraform plan -out tf.plan
terraform apply tf.plan
```

Terraform creates:

- A dedicated VPC with public/private subnets and managed NAT
- An EKS cluster with a managed node group sized via the node-group variables
- An ECR repository (`formance-operator` by default)
- An IAM role wired for IRSA (targeting the `system/formance-controller-manager` service account), with any policies you attached

Record the outputs printed at the end—especially `cluster_name`, `region`, `ecr_repository_url`, `operator_iam_role_arn`, and `kubeconfig_command`.

## Step 3 – Configure kubeconfig & test access

Update kubeconfig using the helper command emitted by Terraform or manually:

```
aws eks update-kubeconfig --name <cluster_name> --region <region> [--profile <profile>]
kubectl get nodes
```

You should see the managed node group nodes in `Ready` state. If you plan to let other AWS services talk to this cluster, replicate the IAM role mapping by extending `cluster_admin_role_arns`/`cluster_admin_user_arns`.

## Step 4 – Build and push the operator image

From repository root:

```
AWS_REGION=<region> AWS_ACCOUNT_ID=<account-id> \
  ./deploy/aws/scripts/build_and_push.sh
```

Environment overrides:

- `IMG` – supply a fully-qualified registry reference if you want to reuse an existing registry
- `TAG` – custom tag (defaults to current git short SHA)
- `PLATFORM` – default `linux/amd64`; set `linux/arm64` if your nodes are Graviton

The script runs `go test`, compiles `cmd/main.go`, builds `build.Dockerfile`, creates the ECR repository if needed, logs in, and pushes the image.

## Step 5 – Deploy the operator

1. Annotate the controller manager service account with the IAM role created by Terraform:

   ```
   kubectl create namespace system --dry-run=client -o yaml | kubectl apply -f -
   kubectl annotate serviceaccount -n system formance-controller-manager \
     eks.amazonaws.com/role-arn=<operator_iam_role_arn> \
     --overwrite
   ```

2. Install CRDs and deploy the controller:

   ```
   IMG=<ecr_repository_url>:<tag> ./deploy/aws/scripts/deploy_operator.sh
   ```

   Alternatively, run `make install` followed by `make deploy IMG=<image>` manually.

3. Confirm rollout:

   ```
   kubectl get deployment -n system controller-manager
   kubectl get pods -n system
   kubectl logs -n system deployment/controller-manager
   ```

When the deployment reports `AVAILABLE` and logs show `Starting manager`, the controller is ready to reconcile CRDs.

## Step 6 – Seed shared settings for AWS integrations

Leverage the `Settings` CRD (`config/samples/formance.com_v1beta1_settings.yaml`) to publish connection info to modules. A common pattern is to store secrets in AWS Secrets Manager or Parameter Store and expose references via the settings API.

### Postgres (RDS / Aurora)

If you run ledger on RDS, add a setting that advertises the connection string:

```yaml
apiVersion: formance.com/v1beta1
kind: Settings
metadata:
  name: databaseconfiguration0
spec:
  stacks:
    - "*"
  key: postgres.*.uri
  value: postgresql://<user>:<password>@<endpoint>:5432/<database>?sslmode=require
```

To authenticate via IAM instead of static credentials, configure an AWS role and rely on the `aws.service-account` setting described in `docs/09-Configuration reference/01-Settings.md`.

### Other AWS services

- **Secrets Manager**: attach `SecretsManagerReadWrite` (or a scoped inline policy) to `operator_managed_policy_arns`. Services like Payments pick up credentials through Settings references.
- **Event streaming (MSK/NATS)**: extend Terraform to provision the broker, then create `Broker`/`BrokerTopic` CRs referencing the endpoint.
- **OpenTelemetry / CloudWatch**: allow `logs:PutLogEvents` etc. on the operator role and set `otel.*` settings to forward traces/metrics.

## Step 7 – Create a stack and ledger

Apply the sample CRs (tweak names to match your org’s conventions):

```
kubectl apply -f config/samples/formance.com_v1beta1_stack.yaml
kubectl apply -f config/samples/formance.com_v1beta1_ledger.yaml
kubectl apply -f config/samples/formance.com_v1beta1_gateway.yaml
```

Monitor progress:

```
kubectl get stacks,ledgers,gateways -A
kubectl get pods -n <stack-name>
```

## Step 8 – Smoke test the ledger

Forward the service port and interrogate the API:

```
kubectl port-forward -n stack0 svc/ledger 8080:8080 &
PORT_FORWARD_PID=$!

curl http://localhost:8080/_info | jq
curl 'http://localhost:8080/api/v2/ledgers'

kill $PORT_FORWARD_PID
```

For gateway-based routing, annotate the Gateway with an ingress host and let your ALB Ingress Controller provision an endpoint.

## Step 9 – Integrate with CI/CD

- **Image build pipeline**: run `deploy/aws/scripts/build_and_push.sh` from CI with the AWS credentials stored as OIDC/GitHub Actions secrets. Cache Go modules (`GOMODCACHE`) to speed up builds.
- **GitOps**: feed `config/default` through Argo CD or Flux. The Terraform outputs provide all required cluster metadata; commit rendered manifests or rely on `kustomize build` inside your CD job.
- **Automated stack provisioning**: template the CRs (Helm, Jsonnet, Cue) to keep environment-specific values in version control. Environments can share the Terraform state to reuse the same EKS cluster while isolating namespaces.

## Step 10 – Cleanup

To destroy the environment:

```
cd deploy/aws/terraform
terraform destroy
```

ECR repositories with images cannot be destroyed until you delete the tags; the Terraform module sets `repository_force_delete = true`, but if you disabled it make sure to clean up manually. Remove kubeconfig entries with `kubectl config delete-context`.

## Extending the blueprint

- **Multiple services**: reuse the IAM role pattern for other controllers. Each service account can have its own role by copying the `aws_iam_policy_document` logic and updating the `StringEquals` subject.
- **External databases**: add RDS/Aurora Terraform resources and output their endpoints into Settings via templated manifests.
- **Network controls**: integrate AWS Network Firewall, Security Groups for cluster add-ons, or PrivateLink endpoints by expanding `module "vpc"`.
- **Observability**: wire the EKS cluster into Amazon Managed Service for Prometheus/AMP or Amazon Managed Grafana via IRSA-attached service accounts.

For additional configuration knobs, consult:

- `docs/09-Configuration reference/01-Settings.md` – Settings keys accepted by the operator
- `docs/05-Infrastructure services/01-PostgreSQL.md` – RDS and IAM authentication examples
- `docs/04-Modules/` – Module-specific tunables (ledger, gateway, payments, etc.)

This baseline should slot neatly beside your existing AWS workloads: networking is isolated via its own VPC, IAM relies on IRSA, and artifacts live in ECR. Customize as needed to match your organization’s tagging, security, and GitOps standards.
