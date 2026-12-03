"""Assertions run against the mocked AWS account after `terraform apply` (see local-test.sh)."""
import json
import os

import boto3

EP = os.environ.get("AWS_ENDPOINT_URL")  # unset = real AWS
OUT = {k: v["value"] for k, v in json.load(open(os.environ["TF_OUTPUTS"])).items()}
ec2 = boto3.client("ec2", endpoint_url=EP)
s3 = boto3.client("s3", endpoint_url=EP)
iam = boto3.client("iam", endpoint_url=EP)
PASSED = []


def check(name, cond, detail=""):
    if not cond:
        raise SystemExit(f"FAIL: {name} {detail}")
    PASSED.append(name)
    print(f"PASS: {name}" + (f" ({detail})" if detail else ""))

b = OUT["bucket"]
keys = sorted(o["Key"] for o in s3.list_objects_v2(Bucket=b)["Contents"])
check("bucket holds the 2 project files", keys == ["nextwork-file-1.txt", "nextwork-file-2.txt"], str(keys))
# Simulate the guide's CLI session from the instance: aws s3 ls / aws s3 cp
# The bucket policy is already in place, and this request does not come through the VPC endpoint.
if os.environ.get("REAL_AWS"):
    # On real AWS the policy exempts the admin running Terraform (so the bucket can still be torn down);
    # the live deny is demonstrated from the EC2 instance in real-extra.sh.
    stmt = json.loads(s3.get_bucket_policy(Bucket=b)["Policy"])["Statement"][0]
    check("bucket policy denies requests not from the VPC endpoint (admin exempted)",
          stmt["Effect"] == "Deny" and "aws:sourceVpce" in str(stmt["Condition"]) and "aws:PrincipalArn" in str(stmt["Condition"]))
else:
    try:
        s3.put_object(Bucket=b, Key="uploaded-from-outside.txt", Body=b"should be denied")
        denied = False
    except Exception as e:
        denied = "403" in str(e) or "AccessDenied" in str(e)
    check("PutObject from outside the endpoint is denied by the bucket policy (moto enforced it: 403)", denied)
inst = ec2.describe_instances(InstanceIds=[OUT["instance_id"]])["Reservations"][0]["Instances"][0]
check("instance has the S3 instance profile (no static access keys)", "NextWorkEC2S3Access" in inst["IamInstanceProfile"]["Arn"])
pol = iam.get_role_policy(RoleName="NextWorkEC2S3Access", PolicyName="nextwork-bucket-rw")["PolicyDocument"]
check("role policy scoped to this bucket only", all(b in str(s["Resource"]) for s in pol["Statement"]))

import json as _j
ep = ec2.describe_vpc_endpoints(VpcEndpointIds=[OUT["endpoint_id"]])["VpcEndpoints"][0]
check("S3 gateway endpoint in the VPC", ep["VpcEndpointType"] == "Gateway" and ep["ServiceName"].endswith(".s3") and ep["VpcId"] == OUT["vpc_id"])
rt = ec2.describe_route_tables(RouteTableIds=ep["RouteTableIds"])["RouteTables"][0]
check("endpoint attached to the public route table", any(a.get("SubnetId") for a in rt["Associations"]))
pol = _j.loads(s3.get_bucket_policy(Bucket=OUT["bucket"])["Policy"])
st = pol["Statement"][0]
check("bucket policy denies all access not via the endpoint",
      st["Effect"] == "Deny" and st["Condition"]["StringNotEquals"]["aws:sourceVpce"] == OUT["endpoint_id"])
keys = sorted(o["Key"] for o in s3.list_objects_v2(Bucket=OUT["bucket"])["Contents"])
check("bucket still holds the 2 project files", keys == ["nextwork-file-1.txt", "nextwork-file-2.txt"])

print(f"ALL {len(PASSED)} CHECKS PASSED")
