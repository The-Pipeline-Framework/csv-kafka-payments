#!/usr/bin/env bash
set -euo pipefail
pilot_repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
cd "$pilot_repo"
args=()
if [[ -n "${TPF_MAVEN_ARGS_FILE:-}" ]]; then
  while IFS= read -r -d '' argument; do args+=("$argument"); done < "$TPF_MAVEN_ARGS_FILE"
else
  read -r -a args <<< "${MAVEN_ARGS:-}" || true
fi
has_cache=false
for argument in "${args[@]}"; do
  [[ "$argument" != -Dmaven.repo.local=* ]] || has_cache=true
done
if [[ "$has_cache" == false ]]; then args+=("-Dmaven.repo.local=$pilot_repo/.m2/repository"); fi
export PIPELINE_CONFIG="$pilot_repo/config/pipeline.pilot.yaml" PIPELINE_TRANSPORT=REST
./build-pipeline-runtime.sh \
  -pl common,payments-processing-svc,pipeline-runtime-svc,orchestrator-svc \
  -DskipTests -DskipITs=true -Dtpf.build.platform=FUNCTION \
  -Dtpf.build.function.http-bridge=true -Dtpf.build.lambda.scope=compile \
  -Dquarkus.container-image.build=false \
  -Dtpf.await.kafka.reactive-messaging.enabled=false \
  -Dcsv-payments.payment-provider.enabled=false \
  -Dcsv-payments.payment-provider-sqs.enabled=true "${args[@]}"
for module in ingress-lambda-svc worker-lambda-svc provider-lambda-svc; do
  ./mvnw -B -ntp -f "$module/pom.xml" clean verify \
    -Dquarkus.container-image.build=false "${args[@]}"
done
# Resolve the BOM-managed native handler JAR from the active Maven cache (or honor an explicit
# signed fixture override via TPF_PILOT_HOST_FIXTURE_URL + TPF_PILOT_HOST_FIXTURE_SHA256).
HOST_JAR="$pilot_repo/target/pilot-published-host.jar"
if [[ -n "${TPF_PILOT_HOST_FIXTURE_URL:-}" ]]; then
  : "${TPF_PILOT_HOST_FIXTURE_SHA256:?TPF_PILOT_HOST_FIXTURE_SHA256 is required when TPF_PILOT_HOST_FIXTURE_URL is set}"
  python3 - <<'PY'
from pathlib import Path
import hashlib, os, tempfile, urllib.request
p=Path('target/pilot-published-host.jar')
sha=os.environ['TPF_PILOT_HOST_FIXTURE_SHA256']
if p.exists() and hashlib.sha256(p.read_bytes()).hexdigest()!=sha:p.unlink()
if not p.exists():
    p.parent.mkdir(exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=p.parent,delete=False) as output:
        temporary=Path(output.name)
        try:
            with urllib.request.urlopen(os.environ['TPF_PILOT_HOST_FIXTURE_URL'],timeout=60) as response:
                output.write(response.read())
            output.flush()
            if hashlib.sha256(temporary.read_bytes()).hexdigest()!=sha:
                raise RuntimeError('Published native host fixture digest mismatch')
            temporary.replace(p)
        finally:
            temporary.unlink(missing_ok=True)
PY
  HOST_SHA256="$TPF_PILOT_HOST_FIXTURE_SHA256"
  HOST_SOURCE="pinned-fixture"
else
  rm -rf "$pilot_repo/target/pilot-host-fixture"
  ./mvnw -B -ntp -f durable-action-lambda-svc/pom.xml \
    dependency:copy-dependencies \
    -DincludeGroupIds=org.pipelineframework \
    -DincludeArtifactIds=pipelineframework-aws-durable-coordination-host \
    -DexcludeTransitive=true \
    -DoutputDirectory="$pilot_repo/target/pilot-host-fixture" \
    "${args[@]}"
  resolved_host_jars=("$pilot_repo/target/pilot-host-fixture"/pipelineframework-aws-durable-coordination-host-*.jar)
  if [[ ${#resolved_host_jars[@]} -ne 1 || ! -f "${resolved_host_jars[0]}" ]]; then
    echo "Expected exactly one resolved pipelineframework-aws-durable-coordination-host JAR" >&2
    exit 1
  fi
  cp "${resolved_host_jars[0]}" "$HOST_JAR"
  HOST_SHA256=$(python3 -c 'import hashlib, pathlib, sys; print(hashlib.sha256(pathlib.Path(sys.argv[1]).read_bytes()).hexdigest())' "$HOST_JAR")
  HOST_SOURCE="bom-dependency"
fi
python3 self-host/pilot/run-local-proof.py --execute-workers --probe-part-limit \
  --host-jar "$HOST_JAR" \
  --host-sha256 "$HOST_SHA256" \
  --host-source "$HOST_SOURCE"

# Retain the compiled metadata from the variant that produced the proven ZIPs.
mkdir -p target/pilot-local-proof/worker-variant
cp -R orchestrator-svc/target/classes/META-INF/pipeline target/pilot-local-proof/worker-variant/

# The coordinated smoke gate also exercises the native decoder/strict-codec seam.
# Generate this variant after the worker proof so it cannot replace its metadata.
./build-pipeline-runtime.sh \
  -pl common,payments-processing-svc,pipeline-runtime-svc,orchestrator-svc \
  -DskipTests -DskipITs=true -Dtpf.build.platform=FUNCTION \
  -Dtpf.build.coordination.host=AWS_DURABLE -Dtpf.build.function.http-bridge=false \
  -Dtpf.build.lambda.scope=compile -Dquarkus.container-image.build=false \
  -Dtpf.await.kafka.reactive-messaging.enabled=false \
  -Dcsv-payments.payment-provider.enabled=false \
  -Dcsv-payments.payment-provider-sqs.enabled=true "${args[@]}"
./mvnw -B -ntp -f durable-action-lambda-svc/pom.xml clean verify \
  -Dquarkus.container-image.build=false "${args[@]}"
