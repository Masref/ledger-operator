terraform {
  required_version = ">= 1.6.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region  = var.region
  profile = var.profile
}

locals {
  configure_kubernetes_provider = !var.skip_kubernetes_provider
  use_existing_vpc              = var.existing_vpc_id != ""
}

data "aws_eks_cluster" "this" {
  count = local.configure_kubernetes_provider ? 1 : 0
  name  = module.eks.cluster_name
}

data "aws_eks_cluster_auth" "this" {
  count = local.configure_kubernetes_provider ? 1 : 0
  name  = module.eks.cluster_name
}

provider "kubernetes" {
  host                   = local.configure_kubernetes_provider ? data.aws_eks_cluster.this[0].endpoint : ""
  cluster_ca_certificate = local.configure_kubernetes_provider ? base64decode(data.aws_eks_cluster.this[0].certificate_authority[0].data) : ""
  token                  = local.configure_kubernetes_provider ? data.aws_eks_cluster_auth.this[0].token : ""
}

data "aws_caller_identity" "this" {}

data "aws_availability_zones" "available" {
  state = "available"
}

data "aws_vpc" "existing" {
  count = local.use_existing_vpc ? 1 : 0
  id    = var.existing_vpc_id
}

locals {
  azs = slice(data.aws_availability_zones.available.names, 0, var.az_count)

  private_subnets = [for index in range(var.az_count) : cidrsubnet(var.vpc_cidr, 4, index)]
  public_subnets  = [for index in range(var.az_count) : cidrsubnet(var.vpc_cidr, 4, index + var.az_count)]
}

module "vpc" {
  count   = local.use_existing_vpc ? 0 : 1
  source  = "terraform-aws-modules/vpc/aws"
  version = "~> 5.0"

  name = "${var.cluster_name}-vpc"
  cidr = var.vpc_cidr

  azs             = local.azs
  private_subnets = local.private_subnets
  public_subnets  = local.public_subnets

  map_public_ip_on_launch = true
  enable_dns_hostnames = true
  enable_dns_support   = true

  enable_nat_gateway         = var.enable_nat_gateway
  single_nat_gateway         = true
  enable_vpn_gateway         = false
  manage_default_security_group = true

  public_subnet_tags = {
    "kubernetes.io/role/elb" = "1"
  }

  private_subnet_tags = {
    "kubernetes.io/role/internal-elb" = "1"
    "kubernetes.io/cluster/${var.cluster_name}" = "shared"
  }

  tags = var.tags
}

locals {
  resolved_vpc_id          = local.use_existing_vpc ? var.existing_vpc_id : module.vpc[0].vpc_id
  resolved_vpc_cidr_block  = local.use_existing_vpc ? data.aws_vpc.existing[0].cidr_block : module.vpc[0].vpc_cidr_block
  resolved_public_subnets  = local.use_existing_vpc ? (length(var.existing_public_subnet_ids) > 0 ? var.existing_public_subnet_ids : var.existing_private_subnet_ids) : module.vpc[0].public_subnets
  resolved_private_subnets = local.use_existing_vpc ? (length(var.existing_private_subnet_ids) > 0 ? var.existing_private_subnet_ids : var.existing_public_subnet_ids) : module.vpc[0].private_subnets
  worker_subnet_ids        = local.use_existing_vpc ? (length(var.existing_private_subnet_ids) > 0 ? var.existing_private_subnet_ids : var.existing_public_subnet_ids) : (var.enable_nat_gateway ? module.vpc[0].private_subnets : module.vpc[0].public_subnets)
}

module "eks" {
  source  = "terraform-aws-modules/eks/aws"
  version = "~> 19.0"

  cluster_name    = var.cluster_name
  cluster_version = var.cluster_version
  enable_irsa     = true
  manage_aws_auth_configmap = true

  vpc_id                   = local.resolved_vpc_id
  subnet_ids               = local.worker_subnet_ids
  control_plane_subnet_ids = local.resolved_public_subnets

  cluster_endpoint_public_access = true
  cluster_addons = {
    coredns = {}
    kube-proxy = {}
    vpc-cni = {}
  }

  eks_managed_node_groups = {
    default = {
      min_size     = var.node_group_min_size
      max_size     = var.node_group_max_size
      desired_size = var.node_group_desired_size
      instance_types = var.node_group_instance_types
      capacity_type  = "ON_DEMAND"
      labels = {
        "workload" = "formance"
      }
    }
  }

  aws_auth_roles = [
    for role in var.cluster_admin_role_arns : {
      rolearn  = role
      username = "admin:${role}"
      groups   = ["system:masters"]
    }
  ]

  aws_auth_users = [
    for user in var.cluster_admin_user_arns : {
      userarn  = user
      username = "admin:${user}"
      groups   = ["system:masters"]
    }
  ]

  tags = var.tags
}

module "ecr" {
  source  = "terraform-aws-modules/ecr/aws"
  version = "~> 1.7"

  repository_name = var.ecr_repository_name
  repository_force_delete = true
  create_lifecycle_policy  = false
  tags = var.tags
}

module "rds_sg" {
  source  = "terraform-aws-modules/security-group/aws"
  version = "~> 5.0"

  name        = "${var.cluster_name}-rds-sg"
  description = "Security group for RDS instance"
  vpc_id      = local.resolved_vpc_id

  ingress_with_cidr_blocks = concat(
    [
      {
        from_port   = 5432
        to_port     = 5432
        protocol    = "tcp"
        description = "PostgreSQL from cluster VPC"
        cidr_blocks = local.resolved_vpc_cidr_block
      }
    ],
    [
      for cidr in var.allowed_cidr_blocks : {
        from_port   = 5432
        to_port     = 5432
        protocol    = "tcp"
        description = "Whitelisted client access"
        cidr_blocks = cidr
      }
    ]
  )

  egress_with_cidr_blocks = [
    {
      from_port   = 0
      to_port     = 0
      protocol    = "-1"
      cidr_blocks = "0.0.0.0/0"
    }
  ]

  tags = var.tags
}

module "rds" {
  source  = "terraform-aws-modules/rds/aws"
  version = "~> 6.0"

  identifier = "${var.cluster_name}-db"

  engine               = "postgres"
  engine_version       = "15"
  family               = "postgres15"
  major_engine_version = "15"
  instance_class       = var.rds_instance_class

  allocated_storage     = var.rds_allocated_storage
  max_allocated_storage = 100

  db_name  = var.rds_db_name
  username = var.rds_username
  port     = 5432

  manage_master_user_password = true

  publicly_accessible    = true
  subnet_ids             = local.resolved_public_subnets
  vpc_security_group_ids = [module.rds_sg.security_group_id]
  create_db_subnet_group = true

  skip_final_snapshot = true
  deletion_protection = false

  tags = var.tags
}

data "aws_iam_policy_document" "operator_assume" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    effect  = "Allow"

    condition {
      test     = "StringEquals"
      variable = "${replace(module.eks.oidc_provider, "https://", "")}:sub"
      values   = ["system:serviceaccount:system:formance-controller-manager"]
    }

    principals {
      type        = "Federated"
      identifiers = [module.eks.oidc_provider_arn]
    }
  }
}

resource "aws_iam_role" "operator_sa" {
  name               = "${var.cluster_name}-operator-sa"
  assume_role_policy = data.aws_iam_policy_document.operator_assume.json
  tags               = var.tags
}

resource "aws_iam_role_policy_attachment" "operator_managed" {
  for_each   = toset(var.operator_managed_policy_arns)
  role       = aws_iam_role.operator_sa.name
  policy_arn = each.value
}

resource "aws_iam_policy" "operator_inline" {
  count = var.operator_inline_policy_json == null ? 0 : 1

  name   = "${var.cluster_name}-operator-inline"
  policy = var.operator_inline_policy_json
}

resource "aws_iam_role_policy_attachment" "operator_inline" {
  count      = length(aws_iam_policy.operator_inline)
  role       = aws_iam_role.operator_sa.name
  policy_arn = aws_iam_policy.operator_inline[0].arn
}

locals {
  kubeconfig_command = "aws eks update-kubeconfig --name ${var.cluster_name} --region ${var.region}"
}
# --- BOOTSTRAP SWITCH -----------------------------------------------------------------
variable "skip_kubernetes_provider" {
  description = "Skip configuring the Kubernetes provider until the EKS control plane exists"
  type        = bool
  default     = false
}
