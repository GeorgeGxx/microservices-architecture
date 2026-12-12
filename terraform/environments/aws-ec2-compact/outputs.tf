output "public_ip" {
  description = "Public Elastic IP assigned to the compact host"
  value       = aws_eip.compact_ip.public_ip
}

output "instance_id" {
  description = "EC2 instance ID for deployment automation"
  value       = aws_instance.compact_host.id
}

output "vpc_id" {
  description = "Compact VPC identifier"
  value       = aws_vpc.compact_vpc.id
}

output "subnet_id" {
  description = "Compact public subnet identifier"
  value       = aws_subnet.public.id
}

output "ansible_inventory_line" {
  description = "Ready-to-use Ansible inventory entry matching deploy-compact-stack.yml variables"
  value       = "${aws_eip.compact_ip.public_ip} ansible_user=ubuntu admin_cidr=${var.admin_cidr}"
}
