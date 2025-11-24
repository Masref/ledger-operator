variable "region" {
  description = "AWS region to deploy the cluster"
  type        = string
}

variable "profile" {
  description = "Optional named AWS profile"
  type        = string
  default     = null
}

variable "cluster_name" {
  description = "Name for the EKS cluster"
  type        = string
  default     = "formance-operator"
}

variable "cluster_version" {
  description = "Kubernetes version for EKS"
  type        = string
  default     = "1.31"
}

variable "node_group_instance_types" {
  description = "Instance types for the default managed node group"
  type        = list(string)
  default     = ["m6i.large"]
}

variable "node_group_desired_size" {
  description = "Desired node count"
  type        = number
  default     = 2
}

variable "node_group_min_size" {
  description = "Minimum node count"
  type        = number
  default     = 1
}

variable "node_group_max_size" {
  description = "Maximum node count"
  type        = number
  default     = 4
}

variable "vpc_cidr" {
  description = "CIDR block for the VPC"
  type        = string
  default     = "10.10.0.0/16"
}

variable "az_count" {
  description = "How many availability zones to span"
  type        = number
  default     = 3
}

variable "ecr_repository_name" {
  description = "ECR repository for operator images"
  type        = string
  default     = "formance-operator"
}

variable "operator_managed_policy_arns" {
  description = "Additional AWS managed policy ARNs to attach to the operator service account role"
  type        = list(string)
  default     = []
}

variable "operator_inline_policy_json" {
  description = "Optional inline policy JSON attached to the operator service account role"
  type        = string
  default     = null
}

variable "cluster_admin_role_arns" {
  description = "IAM role ARNs granted system:masters permissions in the cluster"
  type        = list(string)
  default     = []
}

variable "cluster_admin_user_arns" {
  description = "IAM user ARNs granted system:masters permissions in the cluster"
  type        = list(string)
  default     = []
}

variable "tags" {
  description = "Common tags applied to created resources"
  type        = map(string)
  default     = {}
}
