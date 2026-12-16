module "vpc" {
  source = "../../modules/aws/vpc"

  name                 = local.name
  environment          = local.env
  vpc_cidr             = local.cfg.vpc_cidr
  azs                  = var.azs
  public_subnet_cidrs  = local.cfg.public_subnet_cidrs
  private_subnet_cidrs = local.cfg.private_subnet_cidrs
  single_nat_gateway   = local.cfg.single_nat_gateway
  kms_key_arn          = local.cfg.enable_kms ? module.kms[0].key_arn : null
  tags                 = local.tags
}

module "eks" {
  source = "../../modules/aws/eks"

  name                = local.name
  environment         = local.env
  private_subnet_ids  = module.vpc.private_subnet_ids
  public_subnet_ids   = module.vpc.public_subnet_ids
  node_instance_types = local.cfg.node_instance_types
  node_capacity_type  = local.cfg.node_capacity_type
  node_desired_size   = local.cfg.node_desired_size
  node_min_size       = local.cfg.node_min_size
  node_max_size       = local.cfg.node_max_size
  ci_cd_role_arns     = [module.github_actions_oidc.role_arn]
  tags                = local.tags
}

# Production is split across two independent EKS data-plane clusters. Dev and
# staging retain one cluster each. This extra cluster shares the environment
# VPC/subnets, but has independent control plane, node group, IAM and OIDC.
module "eks_dp2" {
  count  = local.env == "prod" ? 1 : 0
  source = "../../modules/aws/eks"

  name                = "${local.name}-dp2"
  environment         = local.env
  private_subnet_ids  = module.vpc.private_subnet_ids
  public_subnet_ids   = module.vpc.public_subnet_ids
  node_instance_types = local.cfg.node_instance_types
  node_capacity_type  = local.cfg.node_capacity_type
  node_desired_size   = local.cfg.node_desired_size
  node_min_size       = local.cfg.node_min_size
  node_max_size       = local.cfg.node_max_size
  ci_cd_role_arns     = [module.github_actions_oidc.role_arn]
  tags                = merge(local.tags, { DataPlane = "2" })
}

module "ecr" {
  source      = "../../modules/aws/ecr"
  environment = local.env
  kms_key_arn = local.cfg.enable_kms ? module.kms[0].key_arn : null
  tags        = local.tags
}

module "rds_postgres" {
  count  = local.cfg.enable_managed_rds ? 1 : 0
  source = "../../modules/aws/rds"

  name               = "${local.name}-postgres"
  environment        = local.env
  db_name            = "microservices_db"
  master_password    = var.db_master_password
  vpc_id             = module.vpc.vpc_id
  private_subnet_ids = module.vpc.private_subnet_ids
  allowed_security_group_ids = compact([
    module.eks.node_security_group_id,
    try(module.eks_dp2[0].node_security_group_id, null)
  ])
  instance_class      = local.cfg.db_instance_class
  multi_az            = local.cfg.db_multi_az
  deletion_protection = local.cfg.deletion_protection
  kms_key_arn         = local.cfg.enable_kms ? module.kms[0].key_arn : null
  tags                = local.tags
}

module "nlb" {
  source = "../../modules/aws/nlb"

  name              = local.name
  environment       = local.env
  aws_region        = var.aws_region
  vpc_id            = module.vpc.vpc_id
  public_subnet_ids = module.vpc.public_subnet_ids
  tags              = local.tags
}

data "aws_iam_policy_document" "aws_lb_controller" {
  statement {
    sid    = "LoadBalancerReadOnly"
    effect = "Allow"
    actions = [
      "acm:DescribeCertificate",
      "acm:ListCertificates",
      "ec2:DescribeAccountAttributes",
      "ec2:DescribeAddresses",
      "ec2:DescribeAvailabilityZones",
      "ec2:DescribeCoipPools",
      "ec2:DescribeInstances",
      "ec2:DescribeInternetGateways",
      "ec2:DescribeNetworkInterfaces",
      "ec2:DescribeSecurityGroups",
      "ec2:DescribeSubnets",
      "ec2:DescribeTags",
      "ec2:DescribeVpcPeeringConnections",
      "ec2:DescribeVpcs",
      "elasticloadbalancing:DescribeListenerCertificates",
      "elasticloadbalancing:DescribeListeners",
      "elasticloadbalancing:DescribeLoadBalancerAttributes",
      "elasticloadbalancing:DescribeLoadBalancers",
      "elasticloadbalancing:DescribeRules",
      "elasticloadbalancing:DescribeSSLPolicies",
      "elasticloadbalancing:DescribeTags",
      "elasticloadbalancing:DescribeTargetGroupAttributes",
      "elasticloadbalancing:DescribeTargetGroups",
      "elasticloadbalancing:DescribeTargetHealth",
      "shield:GetSubscriptionState",
      "wafv2:GetWebACL",
      "wafv2:GetWebACLForResource",
      "wafv2:ListResourcesForWebACL"
    ]
    resources = ["*"]
  }

  statement {
    sid    = "LoadBalancerServiceLinkedRole"
    effect = "Allow"
    actions = [
      "iam:CreateServiceLinkedRole"
    ]
    resources = ["arn:aws:iam::*:role/aws-service-role/elasticloadbalancing.amazonaws.com/AWSServiceRoleForElasticLoadBalancing"]
    condition {
      test     = "StringEquals"
      variable = "iam:AWSServiceName"
      values   = ["elasticloadbalancing.amazonaws.com"]
    }
  }

  statement {
    sid    = "LoadBalancerProvisionAndManage"
    effect = "Allow"
    actions = [
      "ec2:AuthorizeSecurityGroupIngress",
      "ec2:CreateSecurityGroup",
      "ec2:CreateTags",
      "ec2:DeleteSecurityGroup",
      "ec2:DeleteTags",
      "ec2:RevokeSecurityGroupIngress",
      "elasticloadbalancing:AddListenerCertificates",
      "elasticloadbalancing:AddTags",
      "elasticloadbalancing:CreateListener",
      "elasticloadbalancing:CreateLoadBalancer",
      "elasticloadbalancing:CreateRule",
      "elasticloadbalancing:CreateTargetGroup",
      "elasticloadbalancing:DeleteListener",
      "elasticloadbalancing:DeleteLoadBalancer",
      "elasticloadbalancing:DeleteRule",
      "elasticloadbalancing:DeleteTargetGroup",
      "elasticloadbalancing:DeregisterTargets",
      "elasticloadbalancing:ModifyListener",
      "elasticloadbalancing:ModifyLoadBalancerAttributes",
      "elasticloadbalancing:ModifyRule",
      "elasticloadbalancing:ModifyTargetGroup",
      "elasticloadbalancing:ModifyTargetGroupAttributes",
      "elasticloadbalancing:RegisterTargets",
      "elasticloadbalancing:RemoveListenerCertificates",
      "elasticloadbalancing:RemoveTags",
      "elasticloadbalancing:SetIpAddressType",
      "elasticloadbalancing:SetSecurityGroups",
      "elasticloadbalancing:SetSubnets"
    ]
    resources = ["*"]
  }
}

resource "aws_iam_policy" "aws_lb_controller" {
  name        = "${local.name}-${local.env}-lb-controller-policy"
  description = "Least-privilege IAM policy for AWS Load Balancer Controller"
  policy      = data.aws_iam_policy_document.aws_lb_controller.json
  tags        = local.tags
}

module "irsa_lb_controller" {
  source = "../../modules/aws/iam-irsa"

  name                 = local.name
  oidc_provider_arn    = module.eks.oidc_provider_arn
  oidc_issuer_url      = module.eks.oidc_issuer_url
  namespace            = "kube-system"
  service_account_name = "aws-load-balancer-controller"
  policy_arns          = [aws_iam_policy.aws_lb_controller.arn]
  tags                 = local.tags
}

module "irsa_lb_controller_dp2" {
  count  = local.env == "prod" ? 1 : 0
  source = "../../modules/aws/iam-irsa"

  name                 = "${local.name}-dp2"
  oidc_provider_arn    = module.eks_dp2[0].oidc_provider_arn
  oidc_issuer_url      = module.eks_dp2[0].oidc_issuer_url
  namespace            = "kube-system"
  service_account_name = "aws-load-balancer-controller"
  policy_arns          = [aws_iam_policy.aws_lb_controller.arn]
  tags                 = merge(local.tags, { DataPlane = "2" })
}

module "kms" {
  count       = local.cfg.enable_kms ? 1 : 0
  source      = "../../modules/aws/kms"
  name        = local.name
  environment = local.env
  tags        = local.tags
}

module "s3_assets" {
  count       = local.cfg.enable_s3_assets ? 1 : 0
  source      = "../../modules/aws/s3"
  name        = local.name
  environment = local.env
  kms_key_arn = local.cfg.enable_kms ? module.kms[0].key_arn : null
  tags        = local.tags
}

module "elasticache_redis" {
  count       = local.cfg.enable_elasticache ? 1 : 0
  source      = "../../modules/aws/elasticache"
  name        = local.name
  environment = local.env
  vpc_id      = module.vpc.vpc_id
  subnet_ids  = module.vpc.private_subnet_ids
  allowed_security_group_ids = compact([
    module.eks.node_security_group_id,
    try(module.eks_dp2[0].node_security_group_id, null)
  ])
  node_type                  = local.cfg.elasticache_node_type
  num_cache_clusters         = local.cfg.elasticache_num_clusters
  multi_az_enabled           = local.cfg.elasticache_multi_az
  automatic_failover_enabled = local.cfg.elasticache_multi_az
  kms_key_arn                = local.cfg.enable_kms ? module.kms[0].key_arn : null
  tags                       = local.tags
}

module "msk_kafka" {
  count             = local.cfg.enable_msk ? 1 : 0
  source            = "../../modules/aws/msk"
  name              = local.name
  environment       = local.env
  vpc_id            = module.vpc.vpc_id
  client_subnet_ids = module.vpc.private_subnet_ids
  allowed_security_group_ids = compact([
    module.eks.node_security_group_id,
    try(module.eks_dp2[0].node_security_group_id, null)
  ])
  number_of_broker_nodes = local.cfg.msk_broker_nodes
  instance_type          = local.cfg.msk_instance_type
  kms_key_arn            = local.cfg.enable_kms ? module.kms[0].key_arn : null
  tags                   = local.tags
}

module "cloudfront" {
  count                  = local.cfg.enable_cloudfront ? 1 : 0
  source                 = "../../modules/aws/cloudfront"
  name                   = local.name
  environment            = local.env
  s3_bucket_domain_name  = module.s3_assets[0].bucket_regional_domain_name
  s3_bucket_arn          = module.s3_assets[0].bucket_arn
  s3_bucket_id           = module.s3_assets[0].bucket_id
  api_origin_domain_name = module.nlb.dns_name
  acm_certificate_arn    = local.cfg.enable_route53_acm ? module.route53_acm[0].certificate_arn : null
  tags                   = local.tags
}

module "route53_acm" {
  count                 = local.cfg.enable_route53_acm ? 1 : 0
  source                = "../../modules/aws/route53_acm"
  domain_name           = local.cfg.domain_name
  environment           = local.env
  target_alb_dns_name   = module.nlb.dns_name
  target_alb_zone_id    = module.nlb.zone_id
  target_cf_domain_name = local.cfg.enable_cloudfront ? module.cloudfront[0].domain_name : null
  target_cf_zone_id     = local.cfg.enable_cloudfront ? module.cloudfront[0].hosted_zone_id : null
  tags                  = local.tags
}

module "cloudwatch" {
  source             = "../../modules/aws/cloudwatch"
  name               = local.name
  environment        = local.env
  log_retention_days = local.cfg.log_retention_days
  kms_key_arn        = local.cfg.enable_kms ? module.kms[0].key_arn : null
  tags               = local.tags
}

module "github_actions_oidc" {
  source = "../../modules/aws/oidc_github"

  environment          = local.env
  github_repo          = "GeorgeGxx/microservices-architecture"
  create_oidc_provider = true
  tags                 = local.tags
}
