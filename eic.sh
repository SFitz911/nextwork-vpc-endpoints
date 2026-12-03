#!/usr/bin/env bash
# Helpers for SSH into EC2 via EC2 Instance Connect with a throwaway key (no key pairs created in AWS).
# source eic.sh; eic_ssh <public-instance-id> <cmd>; eic_ssh_via <bastion-id> <private-instance-id> <cmd>
KEYDIR=/tmp/eic-key; mkdir -p $KEYDIR; [ -f $KEYDIR/id ] || ssh-keygen -q -t ed25519 -N '' -f $KEYDIR/id
SSHO=(-i $KEYDIR/id -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=15 -o LogLevel=ERROR)
_push(){ aws ec2-instance-connect send-ssh-public-key --instance-id "$1" --instance-os-user ec2-user --ssh-public-key file://$KEYDIR/id.pub --query Success --output text >/dev/null; }
_pubip(){ aws ec2 describe-instances --instance-ids "$1" --query 'Reservations[0].Instances[0].PublicIpAddress' --output text; }
_privip(){ aws ec2 describe-instances --instance-ids "$1" --query 'Reservations[0].Instances[0].PrivateIpAddress' --output text; }
wait_ssh(){ local ip=$(_pubip $1); for i in $(seq 40); do _push $1; ssh "${SSHO[@]}" ec2-user@$ip true 2>/dev/null && return 0; sleep 6; done; echo "ssh to $1 not ready"; return 1; }
eic_ssh(){ local id=$1; shift; _push $id; ssh "${SSHO[@]}" ec2-user@$(_pubip $id) "$@"; }
eic_ssh_via(){ local b=$1 p=$2; shift 2; _push $b; _push $p; ssh "${SSHO[@]}" -o ProxyCommand="ssh ${SSHO[*]} -W %h:%p ec2-user@$(_pubip $b)" ec2-user@$(_privip $p) "$@"; }
