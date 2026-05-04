# DevOps Challenge — Production-Ready Application Environment

A fully automated, production-grade deployment of a Node.js microservice on AWS using Terraform (EC2 + ALB + ASG), Jenkins CI/CD, Docker, and CloudWatch monitoring.

**⚠️ BEFORE DEPLOYMENT**: See [SETUP.md](SETUP.md) for required manual configuration steps.

---

## Architecture Overview

```
                          ┌─────────────────────────────────────────────────────┐
                          │                     AWS Cloud                        │
                          │                                                      │
  Internet ──► Route 53   │  ┌──────────────────────────────────────────────┐   │
  (optional)              │  │              VPC  10.0.0.0/16                 │   │
               │          │  │                                               │   │
               ▼          │  │  ┌─────────────┐      ┌─────────────┐        │   │
        ┌────────────┐    │  │  │ Public AZ-a │      │ Public AZ-b │        │   │
        │    ALB     │────┼──┼─►│  10.0.1.0   │      │  10.0.2.0   │        │   │
        │ (port 80)  │    │  │  └──────┬──────┘      └──────┬──────┘        │   │
        └────────────┘    │  │         │ NAT GW              │ NAT GW        │   │
                          │  │         ▼                     ▼               │   │
                          │  │  ┌─────────────┐      ┌─────────────┐        │   │
                          │  │  │Private AZ-a │      │Private AZ-b │        │   │
                          │  │  │  10.0.10.0  │      │  10.0.11.0  │        │   │
                          │  │  │             │      │             │        │   │
                          │  │  │ ┌─────────┐ │      │ ┌─────────┐ │        │   │
                          │  │  │ │  EC2    │ │      │ │  EC2    │ │        │   │
                          │  │  │ │ (Docker)│ │      │ │ (Docker)│ │        │   │
                          │  │  │ └────┬────┘ │      │ └────┬────┘ │        │   │
                          │  │  └──────┼──────┘      └──────┼──────┘        │   │
                          │  │         └──────────┬──────────┘               │   │
                          │  │                    │                          │   │
                          │  │            ┌───────▼───────┐                  │   │
                          │  │            │  CloudWatch   │                  │   │
                          │  │            │  Logs/Metrics │                  │   │
                          │  │            └───────────────┘                  │   │
                          │  └──────────────────────────────────────────────┘   │
                          │                                                      │
                          │  ┌─────────────┐    ┌─────────────┐                 │
                          │  │     ECR     │    │   S3 (tfstate│                │
                          │  │  (Docker    │    │   + ALB logs)│                │
                          │  │   images)   │    └─────────────┘                 │
                          │  └─────────────┘                                    │
                          └─────────────────────────────────────────────────────┘

CI/CD Flow:
  GitHub Push ──► Jenkins ──► Build/Test ──► Docker Build ──► ECR Push ──► Terraform Apply ──► EC2 Rolling Update
```

### Components

| Component        | Technology             | Purpose                                             |
| ---------------- | ---------------------- | --------------------------------------------------- |
| Application      | Node.js + Express      | Simple microservice with `/`, `/health`, `/metrics` |
| Containerization | Docker (multi-stage)   | Reproducible, minimal production image              |
| Infrastructure   | Terraform (modular)    | VPC, EC2, ALB, ASG, IAM, ECR                        |
| CI/CD            | Jenkins                | Build → Test → Push → Deploy pipeline               |
| Registry         | AWS ECR                | Private Docker image registry                       |
| Scaling          | EC2 Auto Scaling Group | 1–3 instances, CPU-based scaling                    |
| Load Balancing   | AWS ALB                | Health-checked traffic distribution                 |
| Monitoring       | AWS CloudWatch         | Metrics, logs, alarms                               |
| State            | S3 + DynamoDB          | Remote Terraform state with locking                 |

---

## Repository Structure

```
devops-challenge/
├── app/                          # Application source
│   ├── server.js                 # Express app
│   ├── server.test.js            # Jest tests
│   ├── package.json
│   └── Dockerfile                # Multi-stage build
│
├── terraform/                    # Infrastructure as Code
│   ├── main.tf                   # Root module — wires everything together
│   ├── variables.tf
│   ├── outputs.tf
│   ├── environments/
│   │   └── prod/
│   │       └── terraform.tfvars  # Environment values
│   └── modules/
│       ├── vpc/                  # VPC, subnets, IGW, NAT, route tables
│       ├── ec2/                  # ALB, ASG, Launch Template, CloudWatch
│       ├── security-groups/      # ALB and app security groups
│       └── iam/                  # EC2 role, ECR repo, instance profile
│
├── jenkins/
│   ├── docker-compose.jenkins.yml  # Run Jenkins locally via Docker
│   └── jenkins.yaml               # Jenkins Configuration as Code (JCasC)
│
├── monitoring/
│   └── cloudwatch-dashboard.json  # Pre-built CloudWatch dashboard
│
├── .github/
│   └── workflows/
│       └── pr-validation.yml    # GitHub Actions for PR checks
│
├── Jenkinsfile                  # Declarative Jenkins pipeline
├── .gitignore
└── README.md
```

---

## Prerequisites

- AWS account with admin/sufficient permissions
- AWS CLI configured (`aws configure`)
- Terraform ≥ 1.6
- Docker
- Jenkins (local via Docker Compose, or existing instance)
- Node.js 20 (for local development only)

---

## Deployment Steps

### Step 1 — Bootstrap Terraform Remote State

Run once to create the S3 bucket and DynamoDB table for remote state:

```bash
# Create S3 bucket (replace with a globally unique name)
aws s3api create-bucket \
  --bucket devops-challenge-tfstate \
  --region us-east-1

aws s3api put-bucket-versioning \
  --bucket devops-challenge-tfstate \
  --versioning-configuration Status=Enabled

aws s3api put-bucket-encryption \
  --bucket devops-challenge-tfstate \
  --server-side-encryption-configuration \
  '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"}}]}'

# Create DynamoDB table for state locking
aws dynamodb create-table \
  --table-name devops-challenge-tfstate-lock \
  --attribute-definitions AttributeName=LockID,AttributeType=S \
  --key-schema AttributeName=LockID,KeyType=HASH \
  --billing-mode PAY_PER_REQUEST \
  --region us-east-1
```

### Step 2 — Initial Terraform Apply (provision ECR first)

```bash
cd terraform

# Update terraform/main.tf backend block with your bucket name, then:
terraform init
terraform apply \
  -var-file="environments/prod/terraform.tfvars" \
  -var="docker_image=nginx:latest"   # placeholder for first run
```

This creates the ECR repository. Note the output: `ecr_repository_url`.

### Step 3 — Build & Push First Docker Image

```bash
# Authenticate Docker to ECR
aws ecr get-login-password --region us-east-1 | \
  docker login --username AWS --password-stdin <ECR_URL>

# Build and push
cd app
docker build -t <ECR_URL>:latest .
docker push <ECR_URL>:latest
```

### Step 4 — Set Up Jenkins

```bash
# Start Jenkins locally
cd jenkins
docker-compose -f docker-compose.jenkins.yml up -d

# Access Jenkins at http://localhost:8080
# Get initial admin password:
docker exec jenkins cat /var/jenkins_home/secrets/initialAdminPassword
```

**Required Jenkins plugins:** Pipeline, Git, AWS Credentials, Docker Pipeline, AnsiColor, HTML Publisher

**Jenkins Credentials to add** (Manage Jenkins → Credentials):

- ID: `aws-credentials` | Type: AWS Credentials | Your Access Key + Secret Key

**Jenkins Environment Variables to set** (Manage Jenkins → System):

- `AWS_ACCOUNT_ID` — your 12-digit AWS account ID

### Step 5 — Create Jenkins Pipeline Job

1. New Item → Pipeline
2. Pipeline Definition: **Pipeline script from SCM**
3. SCM: Git → your repo URL
4. Script Path: `Jenkinsfile`
5. Branch: `*/main`
6. Save and click **Build Now**

### Step 6 — Verify Deployment

```bash
# Get the ALB DNS name from Terraform output
cd terraform
terraform output app_url

# Test endpoints
curl http://<ALB_DNS>/health
curl http://<ALB_DNS>/metrics
curl http://<ALB_DNS>/
```

---

## CI/CD Pipeline Flow

```
GitHub Push (main)
       │
       ▼
┌─────────────┐
│  1. Checkout │  Clone repo, extract git short SHA for image tag
└──────┬──────┘
       ▼
┌─────────────┐
│  2. Build   │  npm ci — install production + dev dependencies
└──────┬──────┘
       ▼
┌─────────────┐
│  3. Test    │  npm test — Jest unit tests with coverage report
└──────┬──────┘
       ▼
┌──────────────────┐
│ 4. Docker Build  │  Build multi-stage image tagged with git SHA
└────────┬─────────┘
         ▼
┌──────────────────┐
│  5. Push to ECR  │  Push :sha and :latest tags to ECR
└────────┬─────────┘
         ▼
┌──────────────────────┐
│ 6. Terraform Plan    │  Plan with new docker_image variable
└──────────┬───────────┘
           ▼
┌──────────────────────┐
│  7. Deploy (Apply)   │  Rolling instance refresh via ASG
└──────────┬───────────┘
           ▼
┌──────────────────────┐
│  8. Smoke Test       │  Curl /health on ALB — retry up to 5x
└──────────────────────┘
```

---

## Monitoring

### CloudWatch Alarms (auto-provisioned by Terraform)

| Alarm    | Threshold           | Action                  |
| -------- | ------------------- | ----------------------- |
| CPU High | > 70% for 2 periods | Scale out (+1 instance) |
| CPU Low  | < 20% for 2 periods | Scale in (−1 instance)  |

### CloudWatch Log Groups

- `/app/devops-challenge-prod` — application stdout + bootstrap logs

### Importing the Dashboard

```bash
aws cloudwatch put-dashboard \
  --dashboard-name devops-challenge-prod \
  --dashboard-body file://monitoring/cloudwatch-dashboard.json
```

---

## Design Decisions

**EC2 + ASG instead of ECS/EKS**
Chosen for simplicity and direct alignment with the challenge requirements. An ASG with a rolling instance refresh gives zero-downtime deploys without orchestration overhead.

**Terraform modular structure**
Splitting VPC, EC2, IAM, and security groups into separate modules makes each concern independently reusable and testable. A root module wires them together with explicit dependency ordering.

**Jenkins (not GitHub Actions) for deploy**
Jenkins runs the full pipeline including `terraform apply`, which requires persistent AWS credentials and state access. GitHub Actions would need OIDC role configuration; Jenkins was preferred per the challenge brief. GitHub Actions is used only for lightweight PR validation (no AWS access needed).

**Multi-stage Docker build**
The `builder` stage installs all dependencies (including devDependencies for potential build tools); the `runtime` stage copies only the production `node_modules`. This keeps the final image small and free of dev tooling.

**ECR lifecycle policy**
Keeps only the last 10 images to avoid unbounded storage growth.

**Private subnets for EC2**
Application instances live in private subnets and are only reachable through the ALB. The only internet egress is via NAT Gateway. This reduces the attack surface.

---

## Assumptions

- The AWS account has service limits sufficient for: 1 VPC, 1 ALB, 1 ASG, 2 EC2 t3.micro instances, 1 ECR repository.
- A Jenkins instance is available (locally via Docker Compose, or an existing server).
- The deployer has `AdministratorAccess` or equivalent IAM permissions to provision the listed resources.
- The `us-east-1` region is used throughout; change `aws_region` in `terraform.tfvars` to switch regions (also update the AMI ID).

---

## Limitations & Improvements

| Area       | Current State                                 | Improvement                                                 |
| ---------- | --------------------------------------------- | ----------------------------------------------------------- |
| HTTPS/TLS  | HTTP only                                     | Add ACM certificate + ALB HTTPS listener + Route 53         |
| Secrets    | None required; extend via SSM                 | Use AWS Secrets Manager for DB credentials etc.             |
| Database   | Stateless app, no DB                          | Add RDS in private subnet with Multi-AZ                     |
| SSH access | Open to 0.0.0.0/0                             | Restrict to VPN CIDR, or use Session Manager only           |
| Jenkins HA | Single container                              | Run Jenkins on EC2 with EFS for `jenkins_home`              |
| Rollback   | Manual (`terraform apply` with old image tag) | Jenkins parameterised job with rollback stage               |
| Cost       | NAT GW per AZ (≈ $65/month)                   | Use a single NAT GW for non-prod, or NAT instance           |
| AMI        | Hardcoded AMI ID                              | Use `data "aws_ami"` with SSM Parameter Store latest AL2023 |
