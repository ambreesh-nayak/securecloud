variable "aws_region" {
  type        = string
  description = "AWS deployment region"
  default     = "ap-south-1"
}

variable "project" {
  type    = string
  default = "securecloud"
}

variable "environment" {
  type    = string
  default = "dev"
}

variable "admin_cidr" {
  type        = string
  description = "Public IPv4 CIDR allowed to reach the EKS public API endpoint, e.g. 203.0.113.10/32"
  validation {
    condition     = can(cidrnetmask(var.admin_cidr)) && var.admin_cidr != "0.0.0.0/0"
    error_message = "Set a valid, restricted admin CIDR. 0.0.0.0/0 is prohibited."
  }
}

variable "kubernetes_version" {
  type    = string
  default = "1.34"
}

variable "instance_types" {
  type    = list(string)
  default = ["t3.medium"]
}

variable "single_nat_gateway" {
  type        = bool
  description = "Use one NAT gateway for lower-cost labs. Use false for AZ-resilient production egress."
  default     = true
}

variable "vpc_cidr" {
  type        = string
  description = "IPv4 /16 for the VPC, disjoint from any connected VPC."
  default     = "10.40.0.0/16"

  validation {
    condition     = can(cidrnetmask(var.vpc_cidr)) && endswith(var.vpc_cidr, "/16")
    error_message = "Use a valid IPv4 /16 network."
  }
}
