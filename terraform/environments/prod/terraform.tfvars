# Production Environment — override defaults from variables.tf
aws_region   = "us-east-1"
project_name = "devops-challenge"
environment  = "prod"

# Networking
vpc_cidr             = "10.0.0.0/16"
availability_zones   = ["us-east-1a", "us-east-1b"]
public_subnet_cidrs  = ["10.0.1.0/24", "10.0.2.0/24"]
private_subnet_cidrs = ["10.0.10.0/24", "10.0.11.0/24"]

# EC2
instance_type        = "t3.micro"
# IMPORTANT: ami_id varies by region. This is Amazon Linux 2023 for us-east-1.
# For other regions, find the correct AMI ID:
#   aws ec2 describe-images --owners amazon --filters "Name=name,Values=al2023-ami-*" --query 'Images | sort_by(@, &CreationDate) | [-1].[ImageId, Name]' --region <region>
ami_id               = "ami-0c02fb55956c7d316"  # Amazon Linux 2023 us-east-1
key_name             = ""                         # Set to your key pair name if needed
asg_min_size         = 1
asg_max_size         = 3
asg_desired_capacity = 2

# Application — docker_image is set at deploy time by Jenkins
docker_image = "PLACEHOLDER"   # Jenkins replaces this during deploy
app_port     = 3000
app_version  = "1.0.0"
