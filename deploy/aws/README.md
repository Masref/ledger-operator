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

### Refresh the bundled `kustomize`

The repo ships a macOS binary under `bin/kustomize`, but you should replace it with the version stored in `tmp/` to avoid `error: no objects passed to apply`:

```sh
tar -xzf tmp/kustomize.tar.gz -C tmp
install -m 0755 tmp/kustomize bin/kustomize
bin/kustomize version
```

Repeat this step whenever you switch machines or update the repo.

## Step 1 – Configure Terraform variables

Create `deploy/aws/terraform/terraform.tfvars` (or provide variables via environment) with your desired settings. Minimum example:

```hcl
region                   = "eu-west-2"
profile                  = "default"                   # optional named AWS profile
cluster_name             = "formance-internal"
cluster_version          = "1.31"
node_group_instance_types = ["t3.micro"]
node_group_desired_size  = 1
node_group_min_size      = 1
node_group_max_size      = 1
enable_nat_gateway       = false                       # flip to true if you have spare Elastic IPs
allowed_cidr_blocks      = ["18.135.214.31/32"]        # workstation allow-list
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
- `enable_nat_gateway = false` keeps the deployment within the default Elastic IP quota by placing worker nodes in public subnets. Set it to `true` only if you have at least one spare Elastic IP for the managed NAT Gateway.
- `allowed_cidr_blocks` defines which public IP ranges can reach exposed resources (currently the demo workstation at `18.135.214.31/32`). RDS and any future public services share this allow-list.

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

> **Bootstrap tip:** If you set `skip_kubernetes_provider = true`, run the first `terraform apply` with that flag so the control plane comes up. Once EKS is ready, flip the flag to `false` and re-run `terraform apply` to let Terraform configure the `aws-auth` ConfigMap. This two-step flow avoids the dependency cycle between the kubernetes provider and the EKS module.

### Reuse an existing VPC/subnets (so EKS can reach MSK)

If your Kafka/MSK cluster already lives in a locked-down VPC, drop EKS into the same network instead of creating a fresh one. Set the new variables in `terraform.tfvars`:

```hcl
existing_vpc_id = "vpc-06662a8ffe3d6cc9c"
existing_private_subnet_ids = [
  "subnet-0e9470e788c316fc6",
  "subnet-0da79db945be99544",
  "subnet-0315c5eedfd7ce827",
]
# Use dedicated public subnets if you have them; otherwise reuse the same list
existing_public_subnet_ids = [
  "subnet-0e9470e788c316fc6",
  "subnet-0da79db945be99544",
  "subnet-0315c5eedfd7ce827",
]
```

With those set, Terraform skips creating a new VPC and wires every module (EKS, RDS, security groups) to the existing network. Make sure the MSK security group allows inbound 9092/9098 from the node-group security group (the `eks_managed_node_groups.default` SG ID is printed in the outputs). If you later need public load balancers, ensure `existing_public_subnet_ids` include subnets with an Internet Gateway route.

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

1. Ensure the namespace exists:

   ```
   kubectl create namespace system --dry-run=client -o yaml | kubectl apply -f -
   ```

2. Install CRDs, then roll out the controller with your image:

   ```
   make install
   IMG=<ecr_repository_url>:<tag> make deploy
   ```

   (Alternatively run `IMG=<ecr_repository_url>:<tag> ./deploy/aws/scripts/deploy_operator.sh` to execute both steps.)

3. Annotate the service account with the IAM role produced by Terraform and restart the controller:

   ```
   kubectl annotate serviceaccount -n system formance-controller-manager \
     eks.amazonaws.com/role-arn=<operator_iam_role_arn> --overwrite
   kubectl rollout restart deployment/controller-manager -n system
   ```

4. Confirm rollout:

   ```
   kubectl get deployment -n system controller-manager
   kubectl get pods -n system
   kubectl logs -n system deployment/controller-manager
   ```

When the deployment reports `AVAILABLE` and logs show `Starting manager`, the controller is ready to reconcile CRDs.

## Step 6 – Seed shared settings for AWS integrations

Edit `config/samples/formance.com_v1beta1_settings.yaml` with the real endpoints/credentials emitted by Terraform, then apply it **before** creating stacks:

```sh
cd /path/to/repo
kubectl apply -f config/samples/formance.com_v1beta1_settings.yaml
```

You can reapply this file whenever secrets change; the operator watches Settings resources and reconciles dependent modules automatically.

### Postgres (RDS)

Terraform now provisions a small, publicly accessible Postgres instance (`db.t3.micro`) automatically:

- Lives in the cluster VPC’s public subnets.
- Accepts traffic from both the VPC CIDR (so pods can connect) and the IPs listed in `allowed_cidr_blocks` (default `18.135.214.31/32` for workstation access).
- Emits `rds_endpoint` and `rds_master_password_secret_arn` outputs so you can craft a connection string.

Grab the live connection string:

```bash
cd deploy/aws/terraform
SECRET_ARN=$(terraform output -raw rds_master_password_secret_arn)
DB_PASS=$(aws secretsmanager get-secret-value --secret-id "$SECRET_ARN" --query SecretString --output text | jq -r .password)
ENDPOINT=$(terraform output -raw rds_endpoint)
echo "postgresql://formance:${DB_PASS}@${ENDPOINT}:5432/formance?sslmode=require"
```

Paste that value into `postgres.*.uri` inside `config/samples/formance.com_v1beta1_settings.yaml`. Do **not** leave the placeholder string in place or the operator will crash while provisioning `Database` resources.

If you prefer IAM authentication, add this inline policy to `terraform.tfvars`:

```hcl
operator_inline_policy_json = jsonencode({
  Version = "2012-10-17"
  Statement = [
    {
      Effect = "Allow"
      Action = ["rds-db:connect"]
      Resource = ["arn:aws:rds-db:<region>:<account>:dbuser:<db-resource-id>/<db-user>"]
    }
  ]
})
```

Then set `aws.service-account` in Settings (see `docs/09-Configuration reference/01-Settings.md`) and grant the Postgres user the `rds_iam` role.

### Kafka/MSK streaming

To push ledger events straight into MSK, publish the bootstrap servers and SASL creds through a `broker.dsn` Setting (SASL password must be URL-encoded):

```yaml
apiVersion: formance.com/v1beta1
kind: Settings
metadata:
  name: stack0-msk
spec:
  stacks:
    - stack0
  key: broker.dsn
  value: kafka://b-1.my-msk.abcd.kafka.eu-west-2.amazonaws.com:9098,b-2.my-msk.abcd.kafka.eu-west-2.amazonaws.com:9098?tls=true&saslEnabled=true&saslMechanism=SCRAM-SHA-512&saslSCRAMSHASize=512&saslUsername=ledger-publisher&saslPassword=%3Curl-encoded-pass%3E
```

Create a `Broker` CR whose `metadata.name` matches the stack (`stack0`). The controller marks it ready once it can reach MSK, after which all modules inject `PUBLISHER_KAFKA_*` env vars automatically. Provision the Kafka topic yourself (for v2.3.0 stacks the ledger publishes to `stack0.ledger`).

Apply a `BrokerTopic` for each service that must publish events (ledger in this example):

```sh
cat <<'EOF' | kubectl apply -f -
apiVersion: formance.com/v1beta1
kind: BrokerTopic
metadata:
  name: stack0-ledger-topic
spec:
  stack: stack0
  service: ledger
EOF
```

Create the Kafka topic(s) inside MSK with the standard tooling:

```sh
kafka-topics.sh --bootstrap-server b-1.my-msk...:9092 \
  --command-config client.properties \
  --create --topic stack0.ledger --replication-factor 3 --partitions 6
```

**Networking checklist**

- **Same VPC or routed VPCs**: either deploy EKS into the MSK VPC (see “Reuse an existing VPC” earlier) or peer the VPCs / attach them to a Transit Gateway so the node-group subnets can reach the MSK subnets.
- **Security groups**: allow inbound TCP 9092/9098 on the MSK broker SG from the EKS node-group security group (printed in Terraform outputs). If you rely on SASL/SCRAM, also allow 2181/9094 as required by your MSK configuration.
- **Settings + topics**: apply `config/samples/formance.com_v1beta1_settings.yaml` after editing the `broker.dsn`, create a `BrokerTopic` for each module that needs streaming (e.g. `service: ledger`), and manually create the Kafka topics (`stack0.ledger`, etc.) with `kafka-topics.sh`.
- **Pod verification**: `kubectl exec -n stack0 deploy/ledger -- env | grep PUBLISHER_KAFKA` should show the bootstrap list and auth flags. From the same pod, `nc -vz <broker> 9092` confirms network reachability before sending traffic.

**Database note for existing RDS clusters**

If you skip the Terraform-managed RDS and point `postgres.*.uri` at an existing database:

- Place the database in the same VPC (or routed VPC) as the EKS worker nodes.
- Grant ingress on port 5432 from the EKS node-group security group or CIDR.
- Update `config/samples/formance.com_v1beta1_settings.yaml` with the correct URI and apply it _before_ creating stacks/ledgers so the operator can build `Database` resources without looping.

**Note regarding EC2 permissions:** The Operator pod does not require EC2 permissions. The underlying EKS nodes already have an instance profile (managed by the EKS module) that handles CNI networking, image pulling, and volume attachment. The `operator_sa` role is strictly for application-layer AWS access (RDS, S3, Secrets).

## Step 7 – Create a stack and ledger

Apply the sample CRs (tweak names to match your org’s conventions):

```
kubectl apply -f config/samples/formance.com_v1beta1_stack.yaml
kubectl apply -f config/samples/formance.com_v1beta1_ledger.yaml
```

`config/samples/formance.com_v1beta1_stack.yaml` now sets `spec.version: v2.3.0`. Every module inherits that tag, so the ledger and its worker pull `ghcr.io/formancehq/ledger:v2.3.0` instead of `:latest`. If you need a different release, change the stack’s `spec.version` (or set `spec.version` on individual modules) before applying them; Settings do **not** control container versions.

Monitor progress:

```
kubectl get stacks,ledgers -A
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
- `docs/04-Modules/` – Module-specific tunables (ledger, payments, etc.)

This baseline should slot neatly beside your existing AWS workloads: networking is isolated via its own VPC, IAM relies on IRSA, and artifacts live in ECR. Customize as needed to match your organization’s tagging, security, and GitOps standards.

## Accessing the managed RDS instance

Terraform exposes the endpoint and password secret automatically:

```bash
cd deploy/aws/terraform
SECRET_ARN=$(terraform output -raw rds_master_password_secret_arn)
DB_PASS=$(aws secretsmanager get-secret-value --secret-id "$SECRET_ARN" --query SecretString --output text | jq -r .password)
ENDPOINT=$(terraform output -raw rds_endpoint)
echo "postgresql://formance:${DB_PASS}@${ENDPOINT}/formance"
```

You can now connect from your workstation (18.135.214.31) or any pod inside the cluster.
