#!/bin/bash
set -euo pipefail

# ── Logging ───────────────────────────────────────────────────────────────────
exec > >(tee /var/log/user-data.log | logger -t user-data -s 2>/dev/console) 2>&1
echo "[$(date)] Starting bootstrap for ${project_name}-${environment}"

# ── System Updates ────────────────────────────────────────────────────────────
yum update -y
yum install -y docker awscli amazon-cloudwatch-agent jq

# ── Docker ────────────────────────────────────────────────────────────────────
systemctl enable docker
systemctl start docker
usermod -aG docker ec2-user

# ── CloudWatch Agent Config ───────────────────────────────────────────────────
cat > /opt/aws/amazon-cloudwatch-agent/etc/amazon-cloudwatch-agent.json <<'CW_EOF'
{
  "agent": {
    "metrics_collection_interval": 60,
    "run_as_user": "root"
  },
  "logs": {
    "logs_collected": {
      "files": {
        "collect_list": [
          {
            "file_path": "/var/log/app/*.log",
            "log_group_name": "/app/${project_name}-${environment}",
            "log_stream_name": "{instance_id}/app",
            "timezone": "UTC"
          },
          {
            "file_path": "/var/log/user-data.log",
            "log_group_name": "/app/${project_name}-${environment}",
            "log_stream_name": "{instance_id}/bootstrap",
            "timezone": "UTC"
          }
        ]
      }
    }
  },
  "metrics": {
    "metrics_collected": {
      "mem": {
        "measurement": ["mem_used_percent"],
        "metrics_collection_interval": 60
      },
      "disk": {
        "measurement": ["disk_used_percent"],
        "resources": ["/"],
        "metrics_collection_interval": 60
      }
    },
    "append_dimensions": {
      "InstanceId": "$${aws:InstanceId}",
      "AutoScalingGroupName": "$${aws:AutoScalingGroupName}"
    }
  }
}
CW_EOF

/opt/aws/amazon-cloudwatch-agent/bin/amazon-cloudwatch-agent-ctl \
  -a fetch-config \
  -m ec2 \
  -s \
  -c file:/opt/aws/amazon-cloudwatch-agent/etc/amazon-cloudwatch-agent.json

systemctl enable amazon-cloudwatch-agent
systemctl start amazon-cloudwatch-agent

# ── App log directory ─────────────────────────────────────────────────────────
mkdir -p /var/log/app

# ── ECR Authentication ────────────────────────────────────────────────────────
AWS_ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
aws ecr get-login-password --region ${aws_region} | \
  docker login --username AWS --password-stdin \
  "$${AWS_ACCOUNT_ID}.dkr.ecr.${aws_region}.amazonaws.com"

# ── Pull & Run Application Container ─────────────────────────────────────────
docker pull "${docker_image}"

docker run -d \
  --name app \
  --restart unless-stopped \
  -p ${app_port}:${app_port} \
  -e NODE_ENV=production \
  -e PORT=${app_port} \
  -e APP_VERSION="${app_version}" \
  -v /var/log/app:/var/log/app \
  "${docker_image}"

# ── Systemd service to restart container on reboot ───────────────────────────
cat > /etc/systemd/system/app.service <<SERVICE_EOF
[Unit]
Description=Application Docker Container
Requires=docker.service
After=docker.service

[Service]
Restart=always
ExecStart=/usr/bin/docker start -a app
ExecStop=/usr/bin/docker stop app

[Install]
WantedBy=multi-user.target
SERVICE_EOF

systemctl daemon-reload
systemctl enable app

echo "[$(date)] Bootstrap complete — container running on port ${app_port}"
