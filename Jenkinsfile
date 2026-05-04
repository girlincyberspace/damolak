// ─────────────────────────────────────────────────────────────────────────────
// DevOps Challenge — Jenkins Declarative Pipeline
// Stages: Checkout → Build → Test → Docker Build → Push → Deploy
// ─────────────────────────────────────────────────────────────────────────────
pipeline {
    agent any

    environment {
        // AWS
        AWS_REGION          = 'us-east-1'
        AWS_CREDENTIALS_ID  = 'aws-credentials'          // Jenkins credential ID

        // ECR — filled in from Jenkins env or override per job
        ECR_REGISTRY        = "${env.AWS_ACCOUNT_ID}.dkr.ecr.${env.AWS_REGION}.amazonaws.com"
        ECR_REPOSITORY      = 'devops-challenge-prod'
        IMAGE_TAG           = "${env.GIT_COMMIT?.take(7) ?: 'latest'}"
        DOCKER_IMAGE        = "${env.ECR_REGISTRY}/${env.ECR_REPOSITORY}:${env.IMAGE_TAG}"

        // App
        APP_PORT            = '3000'
        ENVIRONMENT         = 'prod'
        PROJECT_NAME        = 'devops-challenge'

        // Terraform
        TF_DIR              = 'terraform'
        TF_VAR_FILE         = 'terraform/environments/prod/terraform.tfvars'
        TF_IN_AUTOMATION    = '1'
    }

    options {
        buildDiscarder(logRotator(numToKeepStr: '10'))
        timeout(time: 30, unit: 'MINUTES')
        timestamps()
        ansiColor('xterm')
    }

    stages {
        // ── 1. Checkout ───────────────────────────────────────────────────────
        stage('Checkout') {
            steps {
                checkout scm
                script {
                    env.GIT_COMMIT_SHORT = sh(
                        script: 'git rev-parse --short HEAD',
                        returnStdout: true
                    ).trim()
                    env.IMAGE_TAG    = env.GIT_COMMIT_SHORT
                    env.DOCKER_IMAGE = "${env.ECR_REGISTRY}/${env.ECR_REPOSITORY}:${env.IMAGE_TAG}"
                    echo "Building image: ${env.DOCKER_IMAGE}"
                }
            }
        }

        // ── 2. Build App ──────────────────────────────────────────────────────
        stage('Build') {
            steps {
                dir('app') {
                    sh 'npm ci'
                }
            }
        }

        // ── 3. Test ───────────────────────────────────────────────────────────
        stage('Test') {
            steps {
                dir('app') {
                    sh 'npm run test:ci'
                }
            }
            post {
                always {
                    junit allowEmptyResults: true,
                          testResults: 'app/coverage/junit.xml'
                    publishHTML([
                        allowMissing: true,
                        alwaysLinkToLastBuild: false,
                        keepAll: true,
                        reportDir: 'app/coverage/lcov-report',
                        reportFiles: 'index.html',
                        reportName: 'Coverage Report'
                    ])
                }
            }
        }

        // ── 4. Docker Build ───────────────────────────────────────────────────
        stage('Docker Build') {
            steps {
                dir('app') {
                    sh """
                        docker build \
                          --build-arg APP_VERSION=${env.IMAGE_TAG} \
                          --label git-commit=${env.IMAGE_TAG} \
                          --label build-date=\$(date -u +%Y-%m-%dT%H:%M:%SZ) \
                          -t ${env.DOCKER_IMAGE} \
                          -t ${env.ECR_REGISTRY}/${env.ECR_REPOSITORY}:latest \
                          .
                    """
                }
            }
        }

        // ── 5. Push to ECR ────────────────────────────────────────────────────
        stage('Push to ECR') {
            steps {
                withCredentials([[$class: 'AmazonWebServicesCredentialsBinding',
                                  credentialsId: env.AWS_CREDENTIALS_ID]]) {
                    sh """
                        aws ecr get-login-password --region ${env.AWS_REGION} | \
                          docker login --username AWS --password-stdin ${env.ECR_REGISTRY}

                        docker push ${env.DOCKER_IMAGE}
                        docker push ${env.ECR_REGISTRY}/${env.ECR_REPOSITORY}:latest
                    """
                }
            }
        }

        // ── 6. Terraform Plan ─────────────────────────────────────────────────
        stage('Terraform Plan') {
            steps {
                withCredentials([[$class: 'AmazonWebServicesCredentialsBinding',
                                  credentialsId: env.AWS_CREDENTIALS_ID]]) {
                    dir(env.TF_DIR) {
                        sh '''
                            terraform init -input=false
                            terraform validate
                        '''
                        sh """
                            terraform plan \
                              -var-file="../${env.TF_VAR_FILE}" \
                              -var="docker_image=${env.DOCKER_IMAGE}" \
                              -var="app_version=${env.IMAGE_TAG}" \
                              -input=false \
                              -out=tfplan
                        """
                    }
                }
            }
        }

        // ── 7. Deploy (Terraform Apply) ───────────────────────────────────────
        stage('Deploy') {
            when {
                branch 'main'  // Only deploy from main branch
            }
            steps {
                withCredentials([[$class: 'AmazonWebServicesCredentialsBinding',
                                  credentialsId: env.AWS_CREDENTIALS_ID]]) {
                    dir(env.TF_DIR) {
                        sh 'terraform apply -input=false -auto-approve tfplan'
                        script {
                            env.ALB_DNS = sh(
                                script: "terraform output -raw alb_dns_name",
                                returnStdout: true
                            ).trim()
                            echo "Application deployed to: http://${env.ALB_DNS}"
                        }
                    }
                }
            }
        }

        // ── 8. Smoke Test ─────────────────────────────────────────────────────
        stage('Smoke Test') {
            when {
                branch 'main'
            }
            steps {
                script {
                    retry(5) {
                        sleep(time: 30, unit: 'SECONDS')
                        sh """
                            STATUS=\$(curl -s -o /dev/null -w "%{http_code}" \
                              http://${env.ALB_DNS}/health)
                            if [ "\$STATUS" != "200" ]; then
                              echo "Health check failed: \$STATUS"
                              exit 1
                            fi
                            echo "Health check passed!"
                        """
                    }
                }
            }
        }
    }

    post {
        success {
            echo "✅ Pipeline succeeded! App live at: http://${env.ALB_DNS ?: 'N/A'}"
        }
        failure {
            echo "❌ Pipeline failed. Check logs above."
            // Add Slack/email notification here:
            // slackSend(color: 'danger', message: "Build FAILED: ${env.JOB_NAME} #${env.BUILD_NUMBER}")
        }
        always {
            // Clean up local Docker images to save disk space
            sh """
                docker rmi ${env.DOCKER_IMAGE} || true
                docker rmi ${env.ECR_REGISTRY}/${env.ECR_REPOSITORY}:latest || true
                docker image prune -f || true
            """
            cleanWs()
        }
    }
}
