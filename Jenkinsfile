pipeline {
    agent { label 'linux-docker-devsecops' }

    options {
        ansiColor('xterm')
        buildDiscarder(logRotator(numToKeepStr: '30', artifactNumToKeepStr: '10'))
        disableConcurrentBuilds(abortPrevious: false)
        skipDefaultCheckout(true)
        timestamps()
        timeout(time: 90, unit: 'MINUTES')
    }

    parameters {
        choice(name: 'SERVICE_SCOPE', choices: ['changed', 'all'], description: 'Services to validate.')
        booleanParam(name: 'SONAR_ENABLED', defaultValue: false, description: 'Run SonarCloud analysis; requires the sonar-token credential.')
    }

    environment {
        HELM_VERSION = '4.3.1'
        SEMGREP_VERSION = '1.188.0'
    }

    stages {
        stage('Checkout and select services') {
            steps {
                deleteDir()
                checkout scm
                sh 'git fetch --no-tags origin +refs/heads/*:refs/remotes/origin/*'
                script {
                    def baseRef = env.CHANGE_TARGET ? "origin/${env.CHANGE_TARGET}" : (env.GIT_PREVIOUS_SUCCESSFUL_COMMIT ?: '')
                    if (!baseRef || sh(script: "git rev-parse --verify '${baseRef}^{commit}' >/dev/null 2>&1", returnStatus: true) != 0) {
                        baseRef = 'HEAD^'
                        if (sh(script: 'git rev-parse --verify HEAD^ >/dev/null 2>&1', returnStatus: true) != 0) {
                            baseRef = 'HEAD'
                        }
                    }

                    def selectorArgs = "--mode ci --base-ref '${baseRef}' --head-ref HEAD --matrix"
                    if (params.SERVICE_SCOPE == 'all') {
                        selectorArgs += ' --all'
                    }
                    def matrixJson = sh(
                        script: "python3 scripts/release_service_detector.py ${selectorArgs}",
                        returnStdout: true
                    ).trim()
                    env.SERVICE_MATRIX = matrixJson
                    env.SERVICE_NAMES = readJSON(text: matrixJson).collect { it['service-name'] }.join(',')
                    echo "Selected services: ${env.SERVICE_NAMES ?: '(none)'}"
                }
            }
        }

        stage('Quality and security gates') {
            parallel {
                stage('Service tests') {
                    steps {
                        script {
                            def services = readJSON(text: env.SERVICE_MATRIX)
                            for (def service : services) {
                                def name = service['service-name']
                                def path = service['service-dir']
                                echo "Testing ${name} (${service['service-type']})"
                                switch (service['service-type']) {
                                    case 'spring-boot':
                                        dir(path) { sh 'mvn -B -T 1C clean test jacoco:report' }
                                        break
                                    case 'react':
                                    case 'frontend':
                                        dir(path) { sh 'npm ci && npm run test:coverage && npm run build' }
                                        break
                                    case 'go':
                                        dir(path) { sh 'go test -v -coverprofile=coverage.out ./...' }
                                        break
                                    case 'nestjs':
                                        dir(path) { sh 'npm ci && npm run typecheck && npm run test:cov && npm run build' }
                                        break
                                    case 'python':
                                        withEnv(["PYTHONPATH=${env.WORKSPACE}/${path}", "CI_SERVICE_NAME=${name}", "CI_SERVICE_DIR=${path}"]) {
                                            sh '''
                                                set -eu
                                                if [ -f "$CI_SERVICE_DIR/requirements.txt" ]; then
                                                  python3 -m pip install --disable-pip-version-check -r "$CI_SERVICE_DIR/requirements.txt"
                                                fi
                                                python3 -m pip install --disable-pip-version-check coverage pytest pytest-cov pytest-asyncio
                                                if [ -d "$CI_SERVICE_DIR/app" ]; then
                                                  (cd "$CI_SERVICE_DIR" && python3 -m pytest --cov=app --cov-report=xml:coverage.xml tests/ -v)
                                                elif [ -d "$CI_SERVICE_DIR/tests" ]; then
                                                  (cd "$CI_SERVICE_DIR" && python3 -m coverage run --source=. -m unittest discover -s tests -v && python3 -m coverage xml -o coverage.xml)
                                                fi
                                            '''
                                        }
                                        break
                                    case 'cosmo-router':
                                        sh 'npx --yes wgc@0.137.0 router compose --input cosmo-router/supergraph.yaml --out cosmo-router/execution-config.json'
                                        sh 'helm version --short 2>/dev/null | grep -q "v${HELM_VERSION}" || bash scripts/install-helm4.sh "v${HELM_VERSION}"'
                                        sh 'helm lint deploy/helm/charts/cosmo-router && helm lint deploy/helm/microservices-umbrella --values deploy/helm/values/values-minikube.yaml'
                                        break
                                    default:
                                        error("Unsupported service type: ${service['service-type']}")
                                }
                            }
                        }
                    }
                }

                stage('Repository security scans') {
                    steps {
                        sh '''
                            set -eu
                            gitleaks git --redact --config devsecops/sast/gitleaks/.gitleaks.toml .
                            docker run --rm -v "$WORKSPACE:/src" -w /src \\
                              "returntocorp/semgrep:${SEMGREP_VERSION}" scan \\
                              --config devsecops/sast/semgrep/semgrep-rules.yaml \\
                              --config p/security-audit --severity ERROR --error --sarif --output semgrep-results.sarif .
                            trivy fs --config devsecops/compliance/trivy/trivy.yaml \\
                              --scanners vuln,misconfig,secret,license --format json --output trivy-fs-report.json .
                            trivy config --config devsecops/compliance/trivy/trivy.yaml \\
                              --exit-code 0 --format json --output trivy-iac-report.json terraform/
                            trivy --version | grep -F 'Version: 0.77.0'
                            gitleaks version
                            if [ -d terraform ]; then
                              terraform fmt -check -recursive terraform
                              for tf_dir in terraform/environments/aws terraform/environments/aws-ec2-compact terraform/environments/aws-ecs-fargate; do
                                terraform -chdir="$tf_dir" init -backend=false -input=false >/dev/null
                                terraform -chdir="$tf_dir" validate
                                tflint --chdir="$tf_dir" --init
                                tflint --chdir="$tf_dir"
                              done
                            fi
                            POSTGRES_PASSWORD=ci REDIS_PASSWORD=ci VAULT_TOKEN=ci KEYCLOAK_ADMIN_PASSWORD=ci \\
                              docker compose -f ansible/templates/docker-compose.compact.yml config --quiet
                            docker compose -f ansible/templates/docker-compose.jenkins-controller.yml config --quiet
                        '''
                    }
                }

                stage('Helm policy checks') {
                    steps {
                        sh 'helm version --short 2>/dev/null | grep -q "v${HELM_VERSION}" || bash scripts/install-helm4.sh "v${HELM_VERSION}"'
                        sh '''
                            set -eu
                            helm dependency build deploy/helm/microservices-umbrella
                            helm template microservices deploy/helm/microservices-umbrella \\
                              --values deploy/helm/values/values-eks-staging.yaml > rendered-staging.yaml
                            helm template microservices deploy/helm/microservices-umbrella \\
                              --values deploy/helm/values/values-eks-prod.yaml > rendered-production.yaml
                            conftest test rendered-staging.yaml --policy devsecops/policies/conftest/
                            conftest test rendered-production.yaml --policy devsecops/policies/conftest/
                        '''
                    }
                }
            }
        }

        stage('SonarCloud analysis') {
            when { expression { params.SONAR_ENABLED && !env.CHANGE_ID } }
            steps {
                script {
                    if (!env.SONAR_ORGANIZATION) {
                        error('Configure SONAR_ORGANIZATION in Jenkins before enabling SONAR_ENABLED.')
                    }
                    def services = readJSON(text: env.SERVICE_MATRIX)
                    withCredentials([string(credentialsId: 'sonar-token', variable: 'SONAR_TOKEN')]) {
                        for (def service : services) {
                            def name = service['service-name']
                            def path = service['service-dir']
                            withEnv(["SONAR_SERVICE=${name}"]) {
                                switch (service['service-type']) {
                                    case 'spring-boot':
                                        dir(path) {
                                            sh '''
                                                mvn -B -T 1C org.sonarsource.scanner.maven:sonar-maven-plugin:5.2.0.4988:sonar \\
                                                  -Dsonar.projectKey="msa-${SONAR_SERVICE}" -Dsonar.projectName="MSA ${SONAR_SERVICE}" \\
                                                  -Dsonar.organization="$SONAR_ORGANIZATION" \\
                                                  -Dsonar.host.url="${SONAR_HOST_URL:-https://sonarcloud.io}" \\
                                                  -Dsonar.java.binaries=target/classes -Dsonar.java.test.binaries=target/test-classes \\
                                                  -Dsonar.coverage.jacoco.xmlReportPaths=target/site/jacoco/jacoco.xml \\
                                                  -Dsonar.qualitygate.wait=true
                                            '''
                                        }
                                        break
                                    case 'react':
                                    case 'frontend':
                                        dir(path) {
                                            sh '''
                                                npx --yes sonarqube-scanner \\
                                                  -Dsonar.projectKey=msa-frontend -Dsonar.projectName="Novashop Storefront" \\
                                                  -Dsonar.organization="$SONAR_ORGANIZATION" \\
                                                  -Dsonar.host.url="${SONAR_HOST_URL:-https://sonarcloud.io}" \\
                                                  -Dsonar.sources=src -Dsonar.exclusions='**/*.test.ts,**/*.test.tsx' \\
                                                  -Dsonar.javascript.lcov.reportPaths=coverage/lcov.info \\
                                                  -Dsonar.qualitygate.wait=true
                                            '''
                                        }
                                        break
                                    case 'nestjs':
                                        dir(path) {
                                            sh '''
                                                npx --yes sonarqube-scanner \\
                                                  -Dsonar.projectKey="msa-${SONAR_SERVICE}" -Dsonar.projectName="MSA ${SONAR_SERVICE}" \\
                                                  -Dsonar.organization="$SONAR_ORGANIZATION" \\
                                                  -Dsonar.host.url="${SONAR_HOST_URL:-https://sonarcloud.io}" \\
                                                  -Dsonar.sources=src -Dsonar.tests=src -Dsonar.test.inclusions='**/*.spec.ts' \\
                                                  -Dsonar.exclusions='**/*.spec.ts,dist/**,node_modules/**' \\
                                                  -Dsonar.javascript.lcov.reportPaths=coverage/lcov.info \\
                                                  -Dsonar.qualitygate.wait=true
                                            '''
                                        }
                                        break
                                    case 'go':
                                        dir(path) {
                                            sh '''
                                                npx --yes sonarqube-scanner \\
                                                  -Dsonar.projectKey="msa-${SONAR_SERVICE}" -Dsonar.projectName="MSA ${SONAR_SERVICE}" \\
                                                  -Dsonar.organization="$SONAR_ORGANIZATION" \\
                                                  -Dsonar.host.url="${SONAR_HOST_URL:-https://sonarcloud.io}" \\
                                                  -Dsonar.sources=. -Dsonar.tests=. -Dsonar.test.inclusions='**/*_test.go' \\
                                                  -Dsonar.exclusions='**/*_test.go,docs/**,scripts/**' \\
                                                  -Dsonar.go.coverage.reportPaths=coverage.out -Dsonar.qualitygate.wait=true
                                            '''
                                        }
                                        break
                                    case 'python':
                                        dir(path) {
                                            sh '''
                                                npx --yes sonarqube-scanner \\
                                                  -Dsonar.projectKey="msa-${SONAR_SERVICE}" -Dsonar.projectName="MSA ${SONAR_SERVICE}" \\
                                                  -Dsonar.organization="$SONAR_ORGANIZATION" \\
                                                  -Dsonar.host.url="${SONAR_HOST_URL:-https://sonarcloud.io}" \\
                                                  -Dsonar.sources=. -Dsonar.tests=tests \\
                                                  -Dsonar.exclusions='tests/**,data/**,Dockerfile*,.venv*/**' \\
                                                  -Dsonar.python.version=3.12 -Dsonar.python.coverage.reportPaths=coverage.xml \\
                                                  -Dsonar.qualitygate.wait=true
                                            '''
                                        }
                                        break
                                }
                            }
                        }
                    }
                }
            }
        }


    }

    post {
        always {
            archiveArtifacts artifacts: 'semgrep-results.sarif,trivy-*-report.json,**/coverage.xml,**/coverage.out,**/lcov.info,**/jacoco.xml', allowEmptyArchive: true, fingerprint: true
        }
        cleanup {
            cleanWs(deleteDirs: true, notFailBuild: true)
        }
    }
}
