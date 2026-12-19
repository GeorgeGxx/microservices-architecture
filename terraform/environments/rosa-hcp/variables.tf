variable "aws_region" {
  description = "AWS region hosting ROSA HCP."
  type        = string
  default     = "us-east-1"
}

variable "cluster_name" {
  description = "ROSA cluster name (immutable after creation)."
  type        = string
  default     = "msa-rosa-prod"
  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,13}[a-z0-9]$", var.cluster_name))
    error_message = "Use a lowercase ROSA name of 3-15 characters, starting with a letter."
  }
}

variable "openshift_version" {
  description = "OpenShift version supported by ROSA in the selected region."
  type        = string
}

variable "private_subnet_ids" {
  description = "Three private subnet IDs in distinct availability zones, prepared for ROSA HCP."
  type        = list(string)
  validation {
    condition     = length(var.private_subnet_ids) == 3 && alltrue([for id in var.private_subnet_ids : can(regex("^subnet-[0-9a-f]+$", id))])
    error_message = "ROSA production requires exactly three valid private subnet IDs in distinct AZs."
  }
}

variable "availability_zones" {
  description = "Three availability zones corresponding to private_subnet_ids."
  type        = list(string)
  validation {
    condition     = length(var.availability_zones) == 3 && length(distinct(var.availability_zones)) == 3
    error_message = "Provide three distinct availability zones corresponding to the private subnets."
  }
}

variable "compute_machine_type" {
  description = "Worker instance type supported by ROSA in the selected region."
  type        = string
  default     = "m5.xlarge"
}
