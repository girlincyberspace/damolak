output "alb_dns_name" {
  description = "Public DNS name of the Application Load Balancer"
  value       = module.ec2.alb_dns_name
}

output "vpc_id" {
  description = "ID of the created VPC"
  value       = module.vpc.vpc_id
}

output "public_subnet_ids" {
  description = "IDs of the public subnets"
  value       = module.vpc.public_subnet_ids
}

output "private_subnet_ids" {
  description = "IDs of the private subnets"
  value       = module.vpc.private_subnet_ids
}

output "asg_name" {
  description = "Name of the Auto Scaling Group"
  value       = module.ec2.asg_name
}

output "ecr_repository_url" {
  description = "ECR repository URL (if created)"
  value       = module.iam.ecr_repository_url
}

output "app_url" {
  description = "Application URL"
  value       = "http://${module.ec2.alb_dns_name}"
}
