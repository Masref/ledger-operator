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

data "aws_caller_identity" "this" {}

data "aws_availability_zones" "available" {
  state = "available"
}

locals {
  azs = slice(data.aws_availability_zones.available.names, 0, var.az_count)

  private_subnets = [for index in range(var.az_count) : cidrsubnet(var.vpc_cidr, 4, index)]
  public_subnets  = [for index in range(var.az_count) : cidrsubnet(var.vpc_cidr, 4, index + var.az_count)]
}

module "vpc" {
  source  = "terraform-aws-modules/vpc/aws"
  version = "~> 5.0"

  name = "${var.cluster_name}-vpc"
  cidr = var.vpc_cidr

  azs             = local.azs
  private_subnets = local.private_subnets
  public_subnets  = local.public_subnets

  enable_dns_hostnames = true
  enable_dns_support   = true

  enable_nat_gateway         = true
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

module "eks" {
  source  = "terraform-aws-modules/eks/aws"
  version = "~> 20.0"

  cluster_name    = var.cluster_name
  cluster_version = var.cluster_version
  enable_irsa     = true
  manage_aws_auth_configmap = true

  vpc_id                   = module.vpc.vpc_id
  subnet_ids               = module.vpc.private_subnets
  control_plane_subnet_ids = module.vpc.public_subnets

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

  authentication_mode = "API"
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
