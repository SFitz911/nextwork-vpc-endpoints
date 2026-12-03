#!/usr/bin/env bash
# Offline test: start a moto AWS mock, terraform apply against it, run checks, destroy.
# Requirements: terraform, python3 with `moto[server]` and `boto3` (pip install -r requirements-dev.txt)
set -euo pipefail
cd "$(dirname "$0")"
PORT=${PORT:-$(python3 -c 'import socket;s=socket.socket();s.bind(("127.0.0.1",0));print(s.getsockname()[1])')}
MOTO=${MOTO:-moto_server}
MOTO_IAM_LOAD_MANAGED_POLICIES=true $MOTO -H 127.0.0.1 -p "$PORT" >/tmp/moto-$PORT.log 2>&1 &
MOTO_PID=$!
cleanup() { terraform destroy -auto-approve -input=false -var "mock_endpoint=http://127.0.0.1:$PORT" >/dev/null 2>&1 || true; kill $MOTO_PID 2>/dev/null || true; rm -rf .terraform terraform.tfstate* .terraform.lock.hcl; }
trap cleanup EXIT
for i in $(seq 30); do curl -s "http://127.0.0.1:$PORT/moto-api/" >/dev/null && break; sleep 0.5; done
export AWS_ACCESS_KEY_ID=mock AWS_SECRET_ACCESS_KEY=mock AWS_DEFAULT_REGION=us-east-1
terraform init -input=false -no-color >/dev/null
terraform validate -no-color
terraform apply -auto-approve -input=false -no-color -var "mock_endpoint=http://127.0.0.1:$PORT" | grep -E "Apply complete|Error" || true
terraform output -no-color
terraform output -json > /tmp/tfout-$PORT.json
AWS_ENDPOINT_URL="http://127.0.0.1:$PORT" TF_OUTPUTS=/tmp/tfout-$PORT.json python3 checks.py
