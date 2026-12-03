# ---- Part 1 foundation: VPC + public subnet + internet gateway ----
resource "aws_vpc" "nextwork" {
  cidr_block           = "10.0.0.0/16"   # 65,536 private IPs for everything we build
  enable_dns_hostnames = true
  tags                 = { Name = "NextWork VPC" }
}

data "aws_availability_zones" "available" {}

resource "aws_subnet" "public" {
  vpc_id                  = aws_vpc.nextwork.id
  cidr_block              = "10.0.0.0/24"  # 256 IPs
  availability_zone       = data.aws_availability_zones.available.names[0]
  map_public_ip_on_launch = true            # what makes it "public" in practice (plus the IGW route)
  tags                    = { Name = "NextWork Public Subnet" }
}

resource "aws_internet_gateway" "igw" {
  vpc_id = aws_vpc.nextwork.id
  tags   = { Name = "NextWork IG" }
}

# ---- Part 2: route table, security group, network ACL ----
resource "aws_route_table" "public" {
  vpc_id = aws_vpc.nextwork.id
  route {
    cidr_block = "0.0.0.0/0"               # all internet-bound traffic...
    gateway_id = aws_internet_gateway.igw.id # ...goes out through the IGW
  }
  tags = { Name = "NextWork Public Route Table" }
}

resource "aws_route_table_association" "public" {
  subnet_id      = aws_subnet.public.id
  route_table_id = aws_route_table.public.id
}

resource "aws_security_group" "web" {
  name        = "NextWork Security Group"
  description = "A Security Group for the NextWork VPC."
  vpc_id      = aws_vpc.nextwork.id
  ingress {
    description = "HTTP from anywhere"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_network_acl" "public" {
  vpc_id     = aws_vpc.nextwork.id
  subnet_ids = [aws_subnet.public.id]
  ingress {
    rule_no    = 100
    protocol   = "-1"
    action     = "allow"
    cidr_block = "0.0.0.0/0"
    from_port  = 0
    to_port    = 0
  }
  egress {
    rule_no    = 100
    protocol   = "-1"
    action     = "allow"
    cidr_block = "0.0.0.0/0"
    from_port  = 0
    to_port    = 0
  }
  tags = { Name = "NextWork Network ACL" }
}

variable "ami_id" {
  type    = string
  default = "ami-12c6146b"
}

resource "random_id" "suffix" { byte_length = 4 }

resource "aws_s3_bucket" "data" {
  bucket        = "nextwork-vpc-project-${random_id.suffix.hex}"
  force_destroy = true
}

resource "aws_s3_object" "files" {
  for_each = { "nextwork-file-1.txt" = "Hello from file 1", "nextwork-file-2.txt" = "Hello from file 2" }
  bucket   = aws_s3_bucket.data.id
  key      = each.key
  content  = each.value
}

# Better than the guide's access keys: an instance profile gives the EC2 instance temporary,
# auto-rotated credentials scoped to this one bucket.
resource "aws_iam_role" "ec2_s3" {
  name = "NextWorkEC2S3Access"
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Action = "sts:AssumeRole", Principal = { Service = "ec2.amazonaws.com" } }]
  })
}

resource "aws_iam_role_policy" "ec2_s3" {
  name = "nextwork-bucket-rw"
  role = aws_iam_role.ec2_s3.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Effect = "Allow", Action = ["s3:ListBucket"], Resource = aws_s3_bucket.data.arn },
      { Effect = "Allow", Action = ["s3:GetObject", "s3:PutObject"], Resource = "${aws_s3_bucket.data.arn}/*" }
    ]
  })
}

resource "aws_iam_instance_profile" "ec2_s3" {
  name = "NextWorkEC2S3Access"
  role = aws_iam_role.ec2_s3.name
}

resource "aws_instance" "web" {
  ami                    = var.ami_id
  instance_type          = "t2.micro"
  subnet_id              = aws_subnet.public.id
  vpc_security_group_ids = [aws_security_group.web.id]
  iam_instance_profile   = aws_iam_instance_profile.ec2_s3.name
  tags                   = { Name = "Instance - NextWork VPC Project" }
}

output "vpc_id" { value = aws_vpc.nextwork.id }
output "bucket" { value = aws_s3_bucket.data.id }
output "instance_id" { value = aws_instance.web.id }

# ---- VPC gateway endpoint: S3 traffic stays on the AWS network (no internet) ----
resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.nextwork.id
  service_name      = "com.amazonaws.${var.region}.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = [aws_route_table.public.id]
}

data "aws_caller_identity" "me" {}

# "Super secure" bucket policy: deny everything that doesn't come through our endpoint.
# (On real AWS this also locks out the console! Add an exception for your admin role if needed.)
resource "aws_s3_bucket_policy" "only_endpoint" {
  bucket = aws_s3_bucket.data.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "DenyAllExceptVpcEndpoint"
      Effect    = "Deny"
      Principal = "*"
      Action    = "s3:*"
      Resource  = [aws_s3_bucket.data.arn, "${aws_s3_bucket.data.arn}/*"]
      Condition = {
        StringNotEquals = { "aws:sourceVpce" = aws_vpc_endpoint.s3.id }
        # Safety valve: never lock out the admin running Terraform, or the bucket (and this policy)
        # could only be removed by the root user. Both conditions must match for the Deny to apply.
        ArnNotEquals = { "aws:PrincipalArn" = data.aws_caller_identity.me.arn }
      }
    }]
  })
}

output "endpoint_id" { value = aws_vpc_endpoint.s3.id }

# ---- Real-AWS only: let ONE IP (yours, as a /32) SSH in to run the guide's commands on the instance.
# Leave empty (default) and no SSH rule is created. The run script passes the runner's IP.
variable "ssh_cidr" {
  type    = string
  default = ""
}

resource "aws_vpc_security_group_ingress_rule" "ssh" {
  count             = var.ssh_cidr == "" ? 0 : 1
  security_group_id = aws_security_group.web.id
  description       = "SSH for EC2 Instance Connect (short-lived keys)"
  ip_protocol       = "tcp"
  from_port         = 22
  to_port           = 22
  cidr_ipv4         = var.ssh_cidr
}
