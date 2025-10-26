terraform {
  source = "/../modules/vpc"
}

include {
  path = find_in_parent_folders()
}

inputs = {
  name_prefix = "staging-eks"
  region      = "eu-central-1"
  azs         = ["eu-central-1a","eu-central-1b"]
  vpc_cidr    = "172.16.0.0/16"
  tags = {
    Environment = "staging"
    Owner       = "devops"
  }
}
