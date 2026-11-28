output "public_ip" {
  description = "Public Elastic IP assigned to the compact host"
  value       = aws_eip.compact_ip.public_ip
}

output "instance_id" {
  description = "EC2 instance ID for deployment automation"
  value       = aws_instance.compact_host.id
}
