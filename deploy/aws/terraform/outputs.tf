output "cluster_name" {
  value       = module.eks.cluster_name
  description = "EKS cluster name"
}

output "cluster_endpoint" {
  value       = module.eks.cluster_endpoint
  description = "EKS control plane endpoint"
}

output "cluster_ca_certificate" {
  value       = module.eks.cluster_certificate_authority_data
  description = "Base64 encoded cluster CA"
}

output "region" {
  value       = var.region
  description = "AWS region"
}

output "ecr_repository_url" {
  value       = module.ecr.repository_url
  description = "ECR repository URI"
}

output "operator_iam_role_arn" {
  value       = aws_iam_role.operator_sa.arn
  description = "IAM role to annotate on the operator service account"
}

output "kubeconfig_command" {
  value       = local.kubeconfig_command
  description = "Convenience command to update kubeconfig"
}

output "rds_endpoint" {
  value       = module.rds.db_instance_endpoint
  description = "RDS connection endpoint"
}

output "rds_master_password_secret_arn" {
  value       = module.rds.db_instance_master_user_secret_arn
  description = "ARN of the Secrets Manager secret containing the master password"
}
