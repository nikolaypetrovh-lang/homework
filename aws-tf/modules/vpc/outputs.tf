output "vpc_id" {
  description = "VPC id"
  value       = aws_vpc.this.id
}

output "public_subnet_ids" {
  description = "IDs of public subnets"
  value       = local.public_subnets
}

output "private_subnet_ids" {
  description = "IDs of private subnets"
  value       = local.private_subnets
}

output "nat_gateway_ids" {
  description = "NAT gateway IDs (map by AZ)"
  value       = { for az, nat in aws_nat_gateway.nat : az => nat.id }
}

output "public_route_table_id" {
  value = aws_route_table.public.id
}

output "private_route_table_ids" {
  value = { for az, rt in aws_route_table.private : az => rt.id }
}

output "s3_vpce_id" {
  value = aws_vpc_endpoint.s3.id
}

output "ssm_vpce_ids" {
  value = { for k, v in aws_vpc_endpoint.ssm : k => v.id }
}
