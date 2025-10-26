provider "aws" {
  region = var.region
}

locals {
  az_count = length(var.availability_zones)
  total_subnets = local.az_count * var.subnets_per_az

  az_indexed = [
    for idx, az in var.availability_zones : {
      az        = az
      az_index  = idx
    }
  ]
}

# VPC
resource "aws_vpc" "this" {
  cidr_block           = var.vpc_cidr
  enable_dns_hostnames = true
  enable_dns_support   = true
  tags = merge(
    {
      Name = "${var.name_prefix}-vpc"
      Env  = var.name_prefix
    },
    var.tags
  )
}

# Internet Gateway
resource "aws_internet_gateway" "igw" {
  vpc_id = aws_vpc.this.id
  tags = merge(
    { Name = "${var.name_prefix}-igw" },
    var.tags
  )
}

# Subnets
resource "aws_subnet" "subnets" {
  for_each = {
    for az_entry in local.az_indexed :
    "${az_entry.az}" => az_entry
  }

  vpc_id            = aws_vpc.this.id
  cidr_block        = cidrsubnet(var.vpc_cidr, 8, each.value.az_index)
  availability_zone = each.value.az
  tags = merge({ Name = "${var.name_prefix}-placeholder-${each.value.az}" }, var.tags)
}

# Full set of subnets (public/private) created with indices
# Create map keys like az0-sub0, az0-sub1, ..., az1-sub3 etc.
locals {
  subnet_defs = flatten([
    for az_entry in local.az_indexed : [
      for sub_in_az in range(0, var.subnets_per_az) : {
        az_index       = az_entry.az_index
        az             = az_entry.az
        sub_in_az      = sub_in_az
        # netnum ensures each subnet uses different /24 under the /16: netnum = az_index * subnets_per_az + sub_in_az
        netnum         = az_entry.az_index * var.subnets_per_az + sub_in_az
        cidr           = cidrsubnet(var.vpc_cidr, 8, az_entry.az_index * var.subnets_per_az + sub_in_az)
        # classify public vs private (for this exercise: sub_in_az 0,1 => public; 2,3 => private)
        kind = sub_in_az < 2 ? "public" : "private"
        name = "${var.name_prefix}-${az_entry.az}-${sub_in_az}-${sub_in_az < 2 ? "pub" : "priv"}"
      }
    ]
  ])
}

resource "aws_subnet" "real_subnets" {
  for_each = { for s in local.subnet_defs : "${s.az}-${s.sub_in_az}" => s }

  vpc_id            = aws_vpc.this.id
  cidr_block        = each.value.cidr
  availability_zone = each.value.az
  map_public_ip_on_launch = each.value.kind == "public" ? true : false

  tags = merge(
    {
      Name = each.value.name
      AZ   = each.value.az
      Kind = each.value.kind
    },
    var.tags
  )
}

locals {
  public_subnets  = [for k, v in aws_subnet.real_subnets : v.id if v.tags["Kind"] == "public"]
  private_subnets = [for k, v in aws_subnet.real_subnets : v.id if v.tags["Kind"] == "private"]

  # group private subnets per AZ (for creating endpoint subnets and private route tables)
  private_subnets_per_az = {
    for az in var.availability_zones :
    az => [ for s in aws_subnet.real_subnets : s.id if s.availability_zone == az && s.tags["Kind"] == "private" ]
  }

  public_subnets_per_az = {
    for az in var.availability_zones :
    az => [ for s in aws_subnet.real_subnets : s.id if s.availability_zone == az && s.tags["Kind"] == "public" ]
  }
}

# NAT Gateways
resource "aws_eip" "nat_eip" {
  for_each = { for az in var.availability_zones : az => az }

  domain = "vpc"
  tags = merge({ Name = "${var.name_prefix}-nat-eip-${each.key}" }, var.tags)
}

resource "aws_nat_gateway" "nat" {
  for_each = { for az in var.availability_zones : az => az }

  allocation_id = aws_eip.nat_eip[each.key].id
  subnet_id     = element(local.public_subnets_per_az[each.key], 0)
  tags = merge({ Name = "${var.name_prefix}-nat-${each.key}" }, var.tags)
  depends_on = [aws_internet_gateway.igw]
}

# Route Tables: public (single) + private per AZ
resource "aws_route_table" "public" {
  vpc_id = aws_vpc.this.id
  tags = merge({ Name = "${var.name_prefix}-rt-public" }, var.tags)
}

resource "aws_route" "public_internet" {
  route_table_id         = aws_route_table.public.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.igw.id
}

# Associate each public subnet with the public route table
resource "aws_route_table_association" "public_assoc" {
  for_each = { for id, s in aws_subnet.real_subnets : id => s if s.tags["Kind"] == "public" }

  subnet_id      = each.value.id
  route_table_id = aws_route_table.public.id
}

# Private route tables: one per AZ, pointing to that AZ's NAT gateway
resource "aws_route_table" "private" {
  for_each = { for az in var.availability_zones : az => az }

  vpc_id = aws_vpc.this.id
  tags = merge({ Name = "${var.name_prefix}-rt-private-${each.key}" }, var.tags)
}

resource "aws_route" "private_nat" {
  for_each = { for az in var.availability_zones : az => az }

  route_table_id         = aws_route_table.private[each.key].id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.nat[each.key].id
}

# Associate private subnets in each AZ to that AZ's private route table
resource "aws_route_table_association" "private_assoc" {
  for_each = {
    for id, s in aws_subnet.real_subnets :
    id => s
    if s.tags["Kind"] == "private"
  }

  subnet_id      = each.value.id
  route_table_id = aws_route_table.private[each.value.availability_zone].id
}

# VPC Endpoints
# S3 - Gateway endpoint
resource "aws_vpc_endpoint" "s3" {
  vpc_id       = aws_vpc.this.id
  service_name = "com.amazonaws.${var.region}.s3"
  vpc_endpoint_type = "Gateway"

  # attach to all private route tables (so private subnets can use it)
  route_table_ids = [for rt in aws_route_table.private : rt.id]

  tags = merge({ Name = "${var.name_prefix}-vpce-s3" }, var.tags)
}

# SSM  endpoints
resource "aws_vpc_endpoint" "ssm" {
  for_each = {
    for svc in ["ssm", "ssmmessages", "ec2messages"] :
    svc => svc
  }

  vpc_id            = aws_vpc.this.id
  service_name      = "com.amazonaws.${var.region}.${each.key}"
  vpc_endpoint_type = "Interface"
  subnet_ids        = flatten([ for az in var.availability_zones : local.private_subnets_per_az[az] ])

  private_dns_enabled = true
  security_group_ids  = [aws_security_group.endpoint_sg.id]

  tags = merge({ Name = "${var.name_prefix}-vpce-${each.key}" }, var.tags)
}

resource "aws_security_group" "endpoint_sg" {
  name        = "${var.name_prefix}-endpoint-sg"
  description = "Security group for interface endpoints in ${var.name_prefix}"
  vpc_id      = aws_vpc.this.id

  ingress {
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = [var.vpc_cidr]
    description = "Allow HTTPS from inside VPC"
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = merge({ Name = "${var.name_prefix}-endpoint-sg" }, var.tags)
}
