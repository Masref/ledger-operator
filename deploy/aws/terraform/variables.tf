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
  default     = ["t3.micro"]
}

variable "node_group_desired_size" {
  description = "Desired node count"
  type        = number
  default     = 1
}

variable "node_group_min_size" {
  description = "Minimum node count"
  type        = number
  default     = 1
}

variable "node_group_max_size" {
  description = "Maximum node count"
  type        = number
  default     = 1
}

variable "vpc_cidr" {
  description = "CIDR block for the VPC"
  type        = string
  default     = "10.10.0.0/16"
}

variable "enable_nat_gateway" {
  description = "Provision a NAT Gateway (requires available Elastic IP). If false, worker nodes are placed in public subnets."
  type        = bool
  default     = false
}

variable "existing_vpc_id" {
  description = "Provide an existing VPC ID to reuse instead of creating a new one."
  type        = string
  default     = ""
}

variable "existing_private_subnet_ids" {
  description = "Private subnet IDs inside the existing VPC (used for worker nodes). Required when existing_vpc_id is set."
  type        = list(string)
  default     = []
}

variable "existing_public_subnet_ids" {
  description = "Public subnet IDs inside the existing VPC (used for control plane/load balancers). Optional; falls back to private subnets when empty."
  type        = list(string)
  default     = []
}

variable "allowed_cidr_blocks" {
  description = "CIDR blocks allowed to reach public endpoints (e.g. SSH, postgres)"
  type        = list(string)
  default     = ["18.135.214.31/32"]
}

variable "rds_instance_class" {
  description = "RDS instance type"
  type        = string
  default     = "db.t3.micro"
}

variable "rds_allocated_storage" {
  description = "Allocated storage in GB"
  type        = number
  default     = 20
}

variable "rds_db_name" {
  description = "Name of the database to create"
  type        = string
  default     = "formance"
}

variable "rds_username" {
  description = "Master username for the RDS instance"
  type        = string
  default     = "formance"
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
