# DevOps Challenge — Setup & Configuration Guide

This guide covers the manual setup steps required before deploying the infrastructure.

---

## Prerequisites

- AWS Account with appropriate IAM permissions
- Terraform >= 1.6.0
- Docker & Docker Compose
- Git
- Node.js 20+ (for local development)

---

## 1. AWS Terraform State Backend Setup

Before running `terraform init`, create the S3 bucket and DynamoDB table for remote state:

```bash
# Create S3 bucket for Terraform state
aws s3api create-bucket \
  --bucket devops-challenge-tfstate \
  --region us-east-1

# Enable versioning on the bucket
aws s3api put-bucket-versioning \
  --bucket devops-challenge-tfstate \
  --versioning-configuration Status=Enabled \
  --region us-east-1

# Create DynamoDB table for state locking
aws dynamodb create-table \
  --table-name devops-challenge-tfstate-lock \
  --attribute-definitions AttributeName=LockID,AttributeType=S \
  --key-schema AttributeName=LockID,KeyType=HASH \
  --billing-mode PAY_PER_REQUEST \
  --region us-east-1
```

---

## 2. AWS Credentials Configuration

Set up AWS credentials for Terraform and Jenkins:

```bash
# Configure AWS CLI with your credentials
aws configure
# Enter AWS Access Key ID
# Enter AWS Secret Access Key
# Enter default region (us-east-1)
# Enter default output format (json)
```

Or set environment variables:

```bash
export AWS_ACCESS_KEY_ID=your_access_key
export AWS_SECRET_ACCESS_KEY=your_secret_key
export AWS_REGION=us-east-1
```

---

## 3. AMI ID Configuration

The `terraform.tfvars` file contains an AMI ID specific to **us-east-1**. If deploying to another region, update it:

```bash
# Find Amazon Linux 2023 AMI for your region
aws ec2 describe-images \
  --owners amazon \
  --filters "Name=name,Values=al2023-ami-*" \
  --query 'Images | sort_by(@, &CreationDate) | [-1].[ImageId, Name]' \
  --region us-west-2  # Change region as needed
```

Update `terraform/environments/prod/terraform.tfvars`:

```hcl
ami_id = "ami-xxxxxxxx"  # Use the AMI ID from above
```

---

## 4. SSH Key Pair (Optional but Recommended)

If you need SSH access to EC2 instances:

```bash
# Create a key pair
aws ec2 create-key-pair \
  --key-name devops-challenge-key \
  --region us-east-1 \
  --query 'KeyMaterial' \
  --output text > ~/.ssh/devops-challenge-key.pem

chmod 600 ~/.ssh/devops-challenge-key.pem
```

Update `terraform/environments/prod/terraform.tfvars`:

```hcl
key_name = "devops-challenge-key"
```

---

## 5. Security Group SSH Access

**CRITICAL**: Update the security group to restrict SSH access to your IP/VPN:

Edit `terraform/modules/security-groups/main.tf`:

```hcl
ingress {
  description = "SSH"
  from_port   = 22
  to_port     = 22
  protocol    = "tcp"
  cidr_blocks = ["203.0.113.45/32"]  # Replace with your IP/VPN CIDR
}
```

To find your public IP:

```bash
curl https://checkip.amazonaws.com
```

---

## 6. Terraform Initialization & Deployment

```bash
cd terraform

# Initialize Terraform (will use remote S3 backend configured above)
terraform init

# Validate configuration
terraform validate

# Review planned changes
terraform plan -var-file="environments/prod/terraform.tfvars"

# Apply infrastructure (only on main branch via Jenkins)
terraform apply -var-file="environments/prod/terraform.tfvars"
```

---

## 7. Jenkins Setup (Local Testing)

### Environment Variables

Create a `.env` file from the template:

```bash
cp .env.example .env
```

Edit `.env` with your values:

```
JENKINS_ADMIN_PASSWORD=your_secure_password
AWS_ACCOUNT_ID=123456789012
AWS_ACCESS_KEY_ID=AKIA...
AWS_SECRET_ACCESS_KEY=...
```

### Start Jenkins

```bash
cd jenkins
docker-compose -f docker-compose.jenkins.yml up -d
```

Access Jenkins at `http://localhost:8080` (admin / password from `.env`)

---

## 8. GitHub Integration

### Setup Webhook

1. Go to your GitHub repository
2. Settings > Webhooks > Add webhook
3. Payload URL: `http://<jenkins-url>/github-webhook/`
4. Content type: `application/json`
5. Events: Push events
6. Save

### Update Jenkins Configuration

Edit `jenkins/jenkins.yaml` and update:

```yaml
url('https://github.com/YOUR_ORG/devops-challenge.git')
```

---

## 9. ECR Registry Setup

The AWS ECR repository is created automatically by Terraform. To authenticate Docker:

```bash
# Get login token
aws ecr get-login-password --region us-east-1 | \
  docker login --username AWS --password-stdin \
  $(aws sts get-caller-identity --query Account --output text).dkr.ecr.us-east-1.amazonaws.com

# Build and push image locally
cd app
docker build -t devops-challenge-prod:latest .

docker tag devops-challenge-prod:latest \
  $(aws sts get-caller-identity --query Account --output text).dkr.ecr.us-east-1.amazonaws.com/devops-challenge-prod:latest

docker push \
  $(aws sts get-caller-identity --query Account --output text).dkr.ecr.us-east-1.amazonaws.com/devops-challenge-prod:latest
```

---

## 10. Application Deployment Flow

```
GitHub Push (main branch)
    ↓
Jenkins Webhook Trigger
    ↓
Checkout → Build → Test → Docker Build → Push to ECR
    ↓
Terraform Plan
    ↓
Terraform Apply (rolling update via ASG)
    ↓
Smoke Tests
    ↓
Application Live
```

---

## Troubleshooting

### Terraform State Lock Issue

```bash
# If state is locked, remove the lock:
aws dynamodb delete-item \
  --table-name devops-challenge-tfstate-lock \
  --key '{"LockID":{"S":"prod/terraform.tfstate"}}'
```

### Jenkins Won't Start

```bash
# Check logs
docker-compose -f jenkins/docker-compose.jenkins.yml logs -f jenkins

# Restart
docker-compose -f jenkins/docker-compose.jenkins.yml restart jenkins
```

### ECR Authentication Expired

```bash
# Re-authenticate
aws ecr get-login-password --region us-east-1 | \
  docker login --username AWS --password-stdin $(aws sts get-caller-identity --query Account --output text).dkr.ecr.us-east-1.amazonaws.com
```

---

## Security Checklist

- [ ] SSH CIDR block updated to restrict access
- [ ] AWS credentials stored securely (never commit `.env`)
- [ ] EC2 key pair stored safely
- [ ] Terraform state encryption enabled
- [ ] ALB logging to S3 configured
- [ ] CloudWatch monitoring enabled
- [ ] GitHub webhook using HTTPS
- [ ] Jenkins admin password strong

---

## Next Steps

1. Follow steps 1–5 above to set up AWS resources
2. Run `terraform init && terraform plan`
3. Test Jenkins locally with `docker-compose up`
4. Configure GitHub webhook
5. Push to main branch to trigger first deployment
