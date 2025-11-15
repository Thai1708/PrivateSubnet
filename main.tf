provider "aws" {
  region     = "ap-southeast-1"
}

resource "aws_vpc" "vpc" {
  cidr_block           = var.vpc_cidr_block
  enable_dns_hostnames = true
  enable_dns_support   = true

  tags = {
    Name = "custom"
  }
}

############################################
# PUBLIC SUBNETS
############################################
resource "aws_subnet" "public_subnet" {
  count = length(var.public_subnet)

  vpc_id            = aws_vpc.vpc.id
  cidr_block        = var.public_subnet[count.index]
  availability_zone = var.availability_zone[count.index]
  map_public_ip_on_launch = true

  tags = {
    Name = "public-subnet-${count.index + 1}"
  }
}

############################################
# PRIVATE SUBNETS
############################################
resource "aws_subnet" "private_subnet" {
  count = length(var.private_subnet)

  vpc_id            = aws_vpc.vpc.id
  cidr_block        = var.private_subnet[count.index]
  availability_zone = var.availability_zone[count.index]

  tags = {
    Name = "private-subnet-${count.index + 1}"
  }
}

############################################
# INTERNET GATEWAY
############################################
resource "aws_internet_gateway" "ig" {
  vpc_id = aws_vpc.vpc.id

  tags = {
    Name = "custom-igw"
  }
}

############################################
# PUBLIC ROUTE TABLE
############################################
resource "aws_route_table" "public" {
  vpc_id = aws_vpc.vpc.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.ig.id
  }

  tags = {
    Name = "public-rt"
  }
}

resource "aws_route_table_association" "public_association" {
  for_each       = { for k, v in aws_subnet.public_subnet : k => v }
  subnet_id      = each.value.id
  route_table_id = aws_route_table.public.id
}

############################################
# NAT GATEWAY
############################################
resource "aws_eip" "nat" {
  depends_on = [aws_internet_gateway.ig]
}

resource "aws_nat_gateway" "public" {
  allocation_id = aws_eip.nat.id
  subnet_id     = aws_subnet.public_subnet[0].id

  tags = {
    Name = "public-nat"
  }
}

############################################
# PRIVATE ROUTE TABLE
############################################
resource "aws_route_table" "private" {
  vpc_id = aws_vpc.vpc.id

  route {
    cidr_block     = "0.0.0.0/0"
    nat_gateway_id = aws_nat_gateway.public.id
  }

  tags = {
    Name = "private-rt"
  }
}

resource "aws_route_table_association" "private_association" {
  for_each       = { for k, v in aws_subnet.private_subnet : k => v }
  subnet_id      = each.value.id
  route_table_id = aws_route_table.private.id
}

# Tạo private key và public key nhưng chưa đặt tên cho key pair
resource "tls_private_key" "generated" {
  algorithm = "RSA"
  rsa_bits  = 4096
}

# Đẩy public key lên EC2
resource "aws_key_pair" "generated" {
  key_name   = "auto-keypair"
  public_key = tls_private_key.generated.public_key_openssh
}

# Lưu file PEM xuống local, vào thư mục home trên Linux dùng distro Ubuntu
resource "local_file" "pem_file" {
  content         = tls_private_key.generated.private_key_pem
  filename        = "${pathexpand("~")}/auto-keypair.pem"
  file_permission = "0400"
}


############################################
# Public Security Group
############################################
resource "aws_security_group" "public_sg" {
  name        = "public-ec2-sg"
  description = "Allow SSH from internet"
  vpc_id      = aws_vpc.vpc.id

  ingress {
    description = "SSH"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]   # bạn có thể thay bằng IP riêng của bạn
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "public-ec2-sg"
  }
}


############################################
# Private Security Group
############################################
resource "aws_security_group" "private_sg" {
  name        = "private-ec2-sg"
  description = "Private EC2 SG"
  vpc_id      = aws_vpc.vpc.id

  # Nếu muốn SSH từ bastion (EC2 public):
  ingress {
    description     = "SSH from public EC2"
    from_port       = 22
    to_port         = 22
    protocol        = "tcp"
    security_groups = [aws_security_group.public_sg.id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "private-ec2-sg"
  }
}


############################################
# EC2 Public Instance
############################################
resource "aws_instance" "public_ec2" {
  ami           = "ami-01938df366ac2d954" # Amazon Linux 2023 (Singapore)
  instance_type = "t2.micro"

  subnet_id                   = aws_subnet.public_subnet[0].id
  vpc_security_group_ids      = [aws_security_group.public_sg.id]

  # Assign public key to EC2 instance
  key_name               = aws_key_pair.generated.key_name

  associate_public_ip_address = true   # Public Instance cần IP public

  tags = {
    Name = "Public-EC2"
  }
}


############################################
# EC2 Private Instance
############################################
resource "aws_instance" "private_ec2" {
  ami           = "ami-01938df366ac2d954" # Amazon Linux 2023 (Singapore)
  instance_type = "t2.micro"

  subnet_id              = aws_subnet.private_subnet[0].id
  vpc_security_group_ids = [aws_security_group.private_sg.id]

  # Assign public key to EC2 instance
  key_name               = aws_key_pair.generated.key_name

  associate_public_ip_address = false   # Quan trọng: không có IP public

  tags = {
    Name = "Private-EC2"
  }
}
