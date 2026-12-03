#!/usr/bin/env bash
# Usage: ./real-aws-run.sh . (uses $AWS_PROFILE; COSTS MONEY while resources exist)
# Usage: real.sh <project-dir> [extra terraform -var args...]
# Real-AWS run: init -> apply -> checks.py -> real-extra.sh -> destroy (always, via trap) -> leftover check.
# Writes a sanitized transcript to <project-dir>/docs/aws-real-run.txt
set -uo pipefail
DIR=$(cd "$1" && pwd); shift
SLUG=$(basename "$DIR")
export AWS_PAGER="" AWS_DEFAULT_REGION=us-east-1
export AWS_PROFILE=${AWS_PROFILE:-default} TF_IN_AUTOMATION=1
ACCT=$(aws sts get-caller-identity --query Account --output text)
RAW=/tmp/real-$SLUG.log
LOG=$DIR/docs/aws-real-run.txt
mkdir -p "$DIR/docs"; : > "$RAW"
cd "$DIR"
say(){ echo "$@" | tee -a "$RAW"; }
run(){ say "\$ $*"; "$@" 2>&1 | tee -a "$RAW"; return ${PIPESTATUS[0]}; }
AMI=$(aws ssm get-parameter --name /aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64 --query Parameter.Value --output text)
VARS=()
grep -q 'variable "ami_id"' *.tf && VARS+=(-var "ami_id=$AMI")
grep -q 'variable "project_tag"' *.tf && VARS+=(-var "project_tag=nextwork-$SLUG")
grep -q 'variable "ssh_cidr"' *.tf && VARS+=(-var "ssh_cidr=0.0.0.0/0")  # runner egress IP rotates; SSH only works with a 60s EC2 Instance Connect key, instance lives minutes
VARS+=("$@")
destroy(){
  if [ "${KEEP:-0}" = 1 ]; then say "KEEP=1: NOT destroying"; return; fi
  say ""; say "=== TEARDOWN $(date '+%Y-%m-%d %H:%M %Z') ==="
  [ -x ./real-pre-destroy.sh ] && run ./real-pre-destroy.sh
  run terraform destroy -auto-approve -input=false -no-color "${VARS[@]}" | grep -E "^(Destroy complete|Error)" 
  for lg in $(aws logs describe-log-groups --query 'logGroups[].logGroupName' --output text | tr '\t' '\n' | grep -E "^/aws/lambda/($(jq -r '[.[] | .value | strings] | join("|")' /tmp/tfout-$SLUG.json 2>/dev/null | sed 's/[^A-Za-z0-9_|-]//g'))$"); do
    say "\$ aws logs delete-log-group --log-group-name $lg   (auto-created by Lambda, not managed by Terraform)"; aws logs delete-log-group --log-group-name "$lg"
  done
  say "\$ terraform state list   (should be empty)"; terraform state list 2>&1 | tee -a "$RAW"
  sleep 20
  say "\$ aws resourcegroupstaggingapi get-resources --tag-filters Key=Project,Values=nextwork-$SLUG"
  aws resourcegroupstaggingapi get-resources --tag-filters Key=Project,Values=nextwork-$SLUG --query 'ResourceTagMappingList[].ResourceARN' --output text 2>&1 | tee -a "$RAW"
  say "(the tagging API can still list just-terminated instances/volumes for a while; direct checks below are authoritative)"
  say "\$ live EC2 instances / volumes / VPCs tagged Project=nextwork-$SLUG (should be empty)"
  aws ec2 describe-instances --filters Name=tag:Project,Values=nextwork-$SLUG Name=instance-state-name,Values=pending,running,stopping,stopped --query 'Reservations[].Instances[].InstanceId' --output text 2>&1 | tee -a "$RAW"
  aws ec2 describe-volumes --filters Name=tag:Project,Values=nextwork-$SLUG --query 'Volumes[].VolumeId' --output text 2>&1 | tee -a "$RAW"
  aws ec2 describe-vpcs --filters Name=tag:Project,Values=nextwork-$SLUG --query 'Vpcs[].VpcId' --output text 2>&1 | tee -a "$RAW"
  say "=== teardown verified $(date '+%H:%M %Z') ==="
  sed -E "s/$ACCT/<ACCOUNT_ID>/g; s/(AKIA|ASIA)[A-Z0-9]{16}/<ACCESS_KEY_ID>/g; s/\x1b\[[0-9;]*m//g" "$RAW" > "$LOG"
  [ -n "${TF_VAR_db_password:-}" ] && sed -i "s/${TF_VAR_db_password}/<REDACTED>/g" "$LOG"
  rm -rf .terraform terraform.tfstate.backup
}
trap destroy EXIT
say "=== REAL AWS RUN: nextwork-$SLUG  $(date '+%Y-%m-%d %H:%M %Z')  region us-east-1 ==="
say "AMI (AL2023 latest via SSM): $AMI"
run terraform init -input=false -no-color | grep -E "Terraform has been successfully|Error" 
run terraform apply -auto-approve -input=false -no-color "${VARS[@]}" | grep -E "^(Apply complete|Error)|Error:" ; 
run terraform output -no-color
terraform output -json > /tmp/tfout-$SLUG.json
[ -f checks.py ] && TF_OUTPUTS=/tmp/tfout-$SLUG.json REAL_AWS=1 run python3 checks.py
[ -x ./real-extra.sh ] && TF_OUTPUTS=/tmp/tfout-$SLUG.json run ./real-extra.sh
say "=== checks finished $(date '+%H:%M %Z') ==="
