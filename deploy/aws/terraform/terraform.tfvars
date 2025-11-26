region                   = "eu-west-2"
profile                  = "default"                   # optional named AWS profile
cluster_name             = "formance-dev"
cluster_version          = "1.31"
node_group_instance_types = ["t3.micro"]
node_group_max_size = 2
node_group_desired_size = 1
skip_kubernetes_provider = false

# Reuse an existing VPC (leave blank to let Terraform create one)
existing_vpc_id = "vpc-06662a8ffe3d6cc9c"
existing_private_subnet_ids = ["subnet-0e9470e788c316fc6", "subnet-0da79db945be99544", "subnet-0315c5eedfd7ce827", "subnet-06a9438dbf9c5500c", "subnet-0bb3a1a82a47c1295", "subnet-0e3b8358fec2f35a9"]
existing_public_subnet_ids  = ["subnet-070f487e75373bcb3", "subnet-0f51dd086cf907835", "subnet-044bb64db62c5c16c"]

cluster_admin_user_arns      = []
cluster_admin_role_arns      = []
operator_managed_policy_arns = []

tags = {
  Environment = "dev"
}