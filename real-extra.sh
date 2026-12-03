#!/usr/bin/env bash
# Real-AWS evidence: S3 access from the instance works THROUGH the gateway endpoint; take the endpoint
# off the route table and the same request goes over the internet and is denied by the bucket policy.
set -u
source "$(dirname "$0")/eic.sh"
OUT=$TF_OUTPUTS; I=$(jq -r .instance_id.value $OUT); B=$(jq -r .bucket.value $OUT); VPCE=$(jq -r .endpoint_id.value $OUT)
RT=$(aws ec2 describe-vpc-endpoints --vpc-endpoint-ids $VPCE --query 'VpcEndpoints[0].RouteTableIds[0]' --output text)
echo "--- public route table now has an S3 prefix-list route via the endpoint"
aws ec2 describe-route-tables --route-table-ids $RT --query 'RouteTables[0].Routes[].[DestinationCidrBlock||DestinationPrefixListId,GatewayId]' --output text
wait_ssh $I || exit 1
echo "--- 1) from the instance, via the endpoint: allowed"
eic_ssh $I "aws s3 ls s3://$B 2>&1 | head -5"
echo "--- 2) detach the endpoint from the route table -> S3 traffic leaves via the internet gateway instead"
aws ec2 modify-vpc-endpoint --vpc-endpoint-id $VPCE --remove-route-table-ids $RT --query Return --output text
sleep 45
eic_ssh $I "aws s3 ls s3://$B 2>&1 | head -3 | sed -E 's/[0-9]{12}/<ACCOUNT_ID>/g'"
echo "(AccessDenied expected: the bucket policy denies anything that doesn't arrive via the endpoint)"
echo "--- 3) re-attach the endpoint -> allowed again"
aws ec2 modify-vpc-endpoint --vpc-endpoint-id $VPCE --add-route-table-ids $RT --query Return --output text
sleep 45
eic_ssh $I "aws s3 ls s3://$B 2>&1 | head -5"
