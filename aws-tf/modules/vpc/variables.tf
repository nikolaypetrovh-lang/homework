variable "vpc_cidr" {
  description = "VPC CIDR block"
  type        = string
  default     = "172.16.0.0/16"
}

variable "region" {
  description = "AWS region"
  type        = string
  default     = "eu-central-1"
}

variable "availability_zones" {
  description = "List of availability zones to use."
  type        = list(string)
  default     = ["eu-central-1a", "eu-central-1b"]
}

variable "tags" {
  description = "Tags for resources"
  type        = map(string)
  default     = {}
}

variable "subnets_per_az" {
  description = "Number of subnets per availability zone"
  type        = number
  default     = 4
}

variable "name_prefix" {
  description = "Prefix for resource names"
  type        = string
  default     = "eks-vpc"
}
