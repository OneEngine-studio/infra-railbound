#!/usr/bin/env bash
# ==============================================================================
# Reconcile / Cleanup Untracked AWS Resources for Railbound Infrastructure
# Used to safely clear orphaned resources from failed runs before S3 backend
# ==============================================================================
set -euo pipefail

REGION="${AWS_REGION:-ap-south-1}"
PROJECT_TAG="Railbound"
NAME_PREFIX="railbound-dev"

echo "======================================================================"
echo "🧹 Reconciling AWS resources in region: $REGION (prefix: $NAME_PREFIX)"
echo "======================================================================"

# 1. Clean up ALB Listeners, ALB, and Target Groups (if any)
echo "▶ Checking for Application Load Balancers..."
ALB_ARNS=$(aws elbv2 describe-load-balancers --region "$REGION" \
  --query "LoadBalancers[?contains(LoadBalancerName, '$NAME_PREFIX')].LoadBalancerArn" \
  --output text 2>/dev/null || true)

if [ -n "$ALB_ARNS" ] && [ "$ALB_ARNS" != "None" ]; then
  for ARN in $ALB_ARNS; do
    echo "  Deleting listeners for ALB: $ARN"
    LISTENERS=$(aws elbv2 describe-listeners --region "$REGION" --load-balancer-arn "$ARN" --query "Listeners[].ListenerArn" --output text 2>/dev/null || true)
    if [ -n "$LISTENERS" ] && [ "$LISTENERS" != "None" ]; then
      for L_ARN in $LISTENERS; do
        aws elbv2 delete-listener --region "$REGION" --listener-arn "$L_ARN" 2>/dev/null || true
      done
    fi
    echo "  Deleting ALB: $ARN"
    aws elbv2 delete-load-balancer --region "$REGION" --load-balancer-arn "$ARN" || true
  done
  echo "  Waiting for ALB deletion to finalize..."
  for ARN in $ALB_ARNS; do
    aws elbv2 wait load-balancers-deleted --region "$REGION" --load-balancer-arns "$ARN" 2>/dev/null || true
  done
  echo "  ALB deletion confirmed."
else
  echo "  No existing ALBs found."
fi

echo "▶ Checking for Target Groups..."
TG_ARNS=$(aws elbv2 describe-target-groups --region "$REGION" \
  --query "TargetGroups[?contains(TargetGroupName, '$NAME_PREFIX')].TargetGroupArn" \
  --output text 2>/dev/null || true)

if [ -n "$TG_ARNS" ] && [ "$TG_ARNS" != "None" ]; then
  for ARN in $TG_ARNS; do
    echo "  Deleting Target Group: $ARN..."
    for attempt in {1..20}; do
      if aws elbv2 delete-target-group --region "$REGION" --target-group-arn "$ARN" 2>/dev/null; then
        echo "  Target group deleted successfully on attempt $attempt."
        break
      fi
      sleep 3
    done
  done
else
  echo "  No existing Target Groups found."
fi

# 2. Terminate EC2 Instances
echo "▶ Checking for EC2 Instances..."
INSTANCE_IDS=$(aws ec2 describe-instances --region "$REGION" \
  --filters "Name=tag:Name,Values=${NAME_PREFIX}*" "Name=instance-state-name,Values=pending,running,stopping,stopped" \
  --query "Reservations[].Instances[].InstanceId" \
  --output text 2>/dev/null || true)

if [ -n "$INSTANCE_IDS" ] && [ "$INSTANCE_IDS" != "None" ]; then
  echo "  Terminating instances: $INSTANCE_IDS"
  aws ec2 terminate-instances --region "$REGION" --instance-ids $INSTANCE_IDS || true
  echo "  Waiting for instances to terminate..."
  aws ec2 wait instance-terminated --region "$REGION" --instance-ids $INSTANCE_IDS 2>/dev/null || true
  echo "  Instances successfully terminated."
else
  echo "  No active EC2 instances found."
fi

# 2b. Release Elastic IPs (they keep billing while they exist, associated or not)
echo "▶ Checking for Elastic IPs..."
EIP_ALLOCS=$(aws ec2 describe-addresses --region "$REGION" \
  --filters "Name=tag:Name,Values=${NAME_PREFIX}*" \
  --query "Addresses[].AllocationId" \
  --output text 2>/dev/null || true)

if [ -n "$EIP_ALLOCS" ] && [ "$EIP_ALLOCS" != "None" ]; then
  for ALLOC in $EIP_ALLOCS; do
    echo "  Releasing Elastic IP: $ALLOC"
    aws ec2 release-address --region "$REGION" --allocation-id "$ALLOC" 2>/dev/null || true
  done
else
  echo "  No Elastic IPs found."
fi

# 3. Delete Key Pair
echo "▶ Checking for EC2 Key Pairs..."
KEY_NAMES=$(aws ec2 describe-key-pairs --region "$REGION" \
  --query "KeyPairs[?contains(KeyName, '$NAME_PREFIX')].KeyName" \
  --output text 2>/dev/null || true)

if [ -n "$KEY_NAMES" ] && [ "$KEY_NAMES" != "None" ]; then
  for KEY in $KEY_NAMES; do
    echo "  Deleting Key Pair: $KEY"
    aws ec2 delete-key-pair --region "$REGION" --key-name "$KEY" 2>/dev/null || true
  done
else
  echo "  No existing Key Pairs found."
fi

# 4. Clean up Security Groups
echo "▶ Checking for Security Groups..."
SG_IDS=$(aws ec2 describe-security-groups --region "$REGION" \
  --filters "Name=group-name,Values=${NAME_PREFIX}*" \
  --query "SecurityGroups[].GroupId" \
  --output text 2>/dev/null || true)

if [ -n "$SG_IDS" ] && [ "$SG_IDS" != "None" ]; then
  for SG_ID in $SG_IDS; do
    echo "  Deleting Security Group: $SG_ID..."
    for attempt in {1..10}; do
      if aws ec2 delete-security-group --region "$REGION" --group-id "$SG_ID" 2>/dev/null; then
        echo "  Security Group $SG_ID deleted successfully."
        break
      fi
      sleep 3
    done
  done
else
  echo "  No existing Security Groups found."
fi

# 5. Clean up Subnets, Route Tables, Internet Gateways, and VPC
echo "▶ Checking for VPCs..."
VPC_IDS=$(aws ec2 describe-vpcs --region "$REGION" \
  --filters "Name=tag:Name,Values=${NAME_PREFIX}*" \
  --query "Vpcs[].VpcId" \
  --output text 2>/dev/null || true)

if [ -n "$VPC_IDS" ] && [ "$VPC_IDS" != "None" ]; then
  for VPC_ID in $VPC_IDS; do
    echo "  Cleaning up dependencies for VPC: $VPC_ID"
    # Detach & Delete Internet Gateways
    IGW_IDS=$(aws ec2 describe-internet-gateways --region "$REGION" \
      --filters "Name=attachment.vpc-id,Values=$VPC_ID" \
      --query "InternetGateways[].InternetGatewayId" --output text 2>/dev/null || true)
    for IGW in $IGW_IDS; do
      if [ -n "$IGW" ] && [ "$IGW" != "None" ]; then
        echo "    Detaching and deleting IGW: $IGW"
        aws ec2 detach-internet-gateway --region "$REGION" --internet-gateway-id "$IGW" --vpc-id "$VPC_ID" 2>/dev/null || true
        aws ec2 delete-internet-gateway --region "$REGION" --internet-gateway-id "$IGW" 2>/dev/null || true
      fi
    done

    # Delete Subnets
    SUBNET_IDS=$(aws ec2 describe-subnets --region "$REGION" \
      --filters "Name=vpc-id,Values=$VPC_ID" \
      --query "Subnets[].SubnetId" --output text 2>/dev/null || true)
    for SUBNET in $SUBNET_IDS; do
      if [ -n "$SUBNET" ] && [ "$SUBNET" != "None" ]; then
        echo "    Deleting Subnet: $SUBNET"
        aws ec2 delete-subnet --region "$REGION" --subnet-id "$SUBNET" 2>/dev/null || true
      fi
    done

    # Delete custom Route Tables
    RT_IDS=$(aws ec2 describe-route-tables --region "$REGION" \
      --filters "Name=vpc-id,Values=$VPC_ID" \
      --query "RouteTables[?Associations[0].Main!=`true`].RouteTableId" --output text 2>/dev/null || true)
    for RT in $RT_IDS; do
      if [ -n "$RT" ] && [ "$RT" != "None" ]; then
        echo "    Deleting Route Table: $RT"
        aws ec2 delete-route-table --region "$REGION" --route-table-id "$RT" 2>/dev/null || true
      fi
    done

    # Delete VPC
    echo "    Deleting VPC: $VPC_ID"
    for attempt in {1..10}; do
      if aws ec2 delete-vpc --region "$REGION" --vpc-id "$VPC_ID" 2>/dev/null; then
        echo "    VPC $VPC_ID deleted successfully."
        break
      fi
      sleep 3
    done
  done
else
  echo "  No existing VPCs found."
fi

echo "======================================================================"
echo "✅ Reconciliation complete for region: $REGION"
echo "======================================================================"
