terraform {
  required_version = ">= 1.10.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    rhcs = {
      source  = "terraform-redhat/rhcs"
      version = "= 1.7.14"
    }
  }

  # Isolated state: ROSA lifecycle must not modify the existing EKS state.
  backend "s3" {
    bucket         = "georgegxx-msa-tfstate-prod"
    key            = "aws/rosa-hcp/cluster.tfstate"
    region         = "us-east-1"
    dynamodb_table = "georgegxx-msa-tflock-prod"
    use_lockfile   = true
    encrypt        = true
  }
}

provider "aws" {
  region = var.aws_region
  default_tags {
    tags = {
      Project     = "microservices-architecture"
      Environment = "rosa-production"
      Platform    = "rosa-hcp"
      ManagedBy   = "terraform"
    }
  }
}

provider "rhcs" {}
