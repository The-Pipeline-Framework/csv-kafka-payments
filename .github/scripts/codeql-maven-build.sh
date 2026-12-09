#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/../.."
maven=(
  ./mvnw -B -ntp
  "-Dmaven.repo.local=$PWD/.m2/repository"
  -Dquarkus.container-image.build=false
)

# Install the reactor and its attached classifier JARs before compiling the standalone POMs.
"${maven[@]}" clean install -DskipTests -DskipITs=true
for module in ingress-lambda-svc worker-lambda-svc; do
  "${maven[@]}" -f "$module/pom.xml" clean test-compile
done

# Generate the REST DTOs and mappers used by the standalone provider.
PIPELINE_CONFIG="$PWD/config/pipeline.container-sqs.tpl" PIPELINE_TRANSPORT=REST \
  ./build-pipeline-runtime.sh -pl common,payments-processing-svc \
    -DskipTests -DskipITs=true -Dquarkus.container-image.build=false \
    -Dtpf.build.platform=FUNCTION -Dtpf.build.lambda.scope=compile
"${maven[@]}" -f provider-lambda-svc/pom.xml clean test-compile \
  -Dquarkus.profile=lambda -Dtpf.build.platform=FUNCTION \
  -Dtpf.build.transport=REST -Dtpf.build.lambda.scope=compile

# Build the native Durable variant before compiling its standalone test sources.
(
  export PIPELINE_CONFIG="$PWD/config/pipeline.pilot.tpl" PIPELINE_TRANSPORT=REST
  ./build-pipeline-runtime.sh -pl common,payments-processing-svc,pipeline-runtime-svc,orchestrator-svc \
    -DskipTests -DskipITs=true -Dquarkus.container-image.build=false \
    -Dtpf.build.platform=FUNCTION -Dtpf.build.coordination.host=AWS_DURABLE \
    -Dtpf.build.lambda.scope=compile -Dtpf.await.kafka.reactive-messaging.enabled=false \
    -Dcsv-payments.payment-provider.enabled=false -Dcsv-payments.payment-provider-sqs.enabled=true
  "${maven[@]}" -f durable-action-lambda-svc/pom.xml clean test-compile
)
