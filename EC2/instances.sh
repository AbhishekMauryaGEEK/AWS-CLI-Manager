#!/bin/bash

INSTANCE_IDS=()
INSTANCE_ID=""

list_instances() {

    echo ""

    run_aws ec2 describe-instances \
        --region "$AWS_REGION" \
        --query 'Reservations[].Instances[].[
            InstanceId,
            State.Name,
            InstanceType,
            PublicIpAddress
        ]' \
        --output table
}

list_instances_numbered() {

    local output
    local index=0
    local id state type ip

    echo ""

    output=$(
        run_aws ec2 describe-instances \
            --region "$AWS_REGION" \
            --query 'Reservations[].Instances[].[
                InstanceId,
                State.Name,
                InstanceType,
                PublicIpAddress
            ]' \
            --output text
    )

    if [ -z "$output" ]; then
        echo "[ERROR] No instances found"
        return 1
    fi

    INSTANCE_IDS=()

    echo "+-----+----------------------+-----------+-----------+-----------------+"
    printf "| %-3s | %-20s | %-9s | %-9s | %-15s |\n" "#" "Instance ID" "State" "Type" "Public IP"
    echo "+-----+----------------------+-----------+-----------+-----------------+"

    while read -r id state type ip; do
        [ -z "$id" ] && continue

        index=$((index + 1))
        INSTANCE_IDS+=("$id")

        if [ -z "$ip" ] || [ "$ip" = "None" ]; then
            ip="-"
        fi

        printf "| %-3s | %-20s | %-9s | %-9s | %-15s |\n" \
            "$index" "$id" "$state" "$type" "$ip"
    done <<< "$output"

    echo "+-----+----------------------+-----------+-----------+-----------------+"
}

select_instance() {

    list_instances_numbered || return 1

    echo ""
    read -r -p "Select Instance (number): " INSTANCE_NUMBER

    if ! [[ "$INSTANCE_NUMBER" =~ ^[0-9]+$ ]] || \
        [ "$INSTANCE_NUMBER" -lt 1 ] || \
        [ "$INSTANCE_NUMBER" -gt "${#INSTANCE_IDS[@]}" ]; then
        echo "[ERROR] Invalid selection"
        return 1
    fi

    INSTANCE_ID="${INSTANCE_IDS[$((INSTANCE_NUMBER - 1))]}"

    echo "[INFO] Selected: $INSTANCE_ID"

    return 0
}

start_instance() {

    select_instance || return

    run_aws ec2 start-instances \
        --region "$AWS_REGION" \
        --instance-ids "$INSTANCE_ID"

    echo ""
    echo "[OK] Start requested"
}

stop_instance() {

    select_instance || return

    run_aws ec2 stop-instances \
        --region "$AWS_REGION" \
        --instance-ids "$INSTANCE_ID"

    echo ""
    echo "[OK] Stop requested"
}

terminate_instance() {

    select_instance || return

    echo ""
    echo "WARNING: This will permanently delete the instance."
    echo ""

    read -r -p "Type DELETE to continue: " confirm

    [[ "$confirm" != "DELETE" ]] && return

    run_aws ec2 terminate-instances \
        --region "$AWS_REGION" \
        --instance-ids "$INSTANCE_ID"

    echo ""
    echo "[OK] Termination requested"
}

ssh_instance() {


echo ""
echo "===== SSH INTO INSTANCE ====="
echo ""

select_instance || return

PUBLIC_IP=$(
    run_aws ec2 describe-instances \
        --region "$AWS_REGION" \
        --instance-ids "$INSTANCE_ID" \
        --query "Reservations[0].Instances[0].PublicIpAddress" \
        --output text
)

if [ -z "$PUBLIC_IP" ] || [ "$PUBLIC_IP" = "None" ]; then
    echo "[ERROR] Could not determine public IP"
    return
fi

echo ""
echo "Select SSH User"
echo "1) ec2-user (Amazon Linux)"
echo "2) ubuntu (Ubuntu)"
echo "3) admin (Debian)"
echo ""

read -r -p "Choice: " USER_CHOICE

case "$USER_CHOICE" in
    1) SSH_USER="ec2-user" ;;
    2) SSH_USER="ubuntu" ;;
    3) SSH_USER="admin" ;;
    *)
        echo "[ERROR] Invalid choice"
        return
        ;;
esac

echo ""
read -r -p "PEM File Path: " PEM_FILE

if [ ! -f "$PEM_FILE" ]; then
    echo "[ERROR] PEM file not found"
    return
fi

chmod 400 "$PEM_FILE" 2>/dev/null

echo ""
echo "[INFO] Connecting to $PUBLIC_IP ..."
echo ""

ssh -i "$PEM_FILE" "$SSH_USER@$PUBLIC_IP"


}

ssm_connect() {

    local ping_status

    echo ""
    echo "===== CONNECT VIA SSM SESSION MANAGER ====="
    echo ""

    select_instance || return

    ping_status=$(
        run_aws ssm describe-instance-information \
            --region "$AWS_REGION" \
            --filters "Key=InstanceIds,Values=$INSTANCE_ID" \
            --query "InstanceInformationList[0].PingStatus" \
            --output text
    )

    if [ "$ping_status" != "Online" ]; then
        echo ""
        echo "[ERROR] Instance is not registered with SSM (PingStatus: ${ping_status:-unknown})"
        echo "[INFO] The instance needs an IAM role with AmazonSSMManagedInstanceCore"
        echo "        and the SSM agent running."
        return
    fi

    if ! command -v session-manager-plugin >/dev/null 2>&1; then
        echo ""
        echo "[ERROR] session-manager-plugin is not installed locally"
        echo "[INFO] Install the AWS Session Manager plugin, then try again."
        return
    fi

    echo ""
    echo "[INFO] Opening session on $INSTANCE_ID ..."
    echo ""

    run_aws ssm start-session \
        --region "$AWS_REGION" \
        --target "$INSTANCE_ID"
}

reboot_instance() {

    echo ""
    echo "===== REBOOT INSTANCE ====="
    echo ""

    select_instance || return

    echo ""
    read -r -p "Are you sure? (y/n): " CONFIRM

    [[ "$CONFIRM" != "y" ]] && return

    run_aws ec2 reboot-instances \
        --region "$AWS_REGION" \
        --instance-ids "$INSTANCE_ID"

    echo ""
    echo "[OK] Reboot command sent."
}

instance_details() {

    echo ""
    echo "===== INSTANCE DETAILS ====="
    echo ""

    select_instance || return

    echo ""

    run_aws ec2 describe-instances \
        --region "$AWS_REGION" \
        --instance-ids "$INSTANCE_ID" \
        --query '
Reservations[0].Instances[0].{
Name:Tags[?Key==`Name`]|[0].Value,
State:State.Name,
Type:InstanceType,
PublicIP:PublicIpAddress,
PrivateIP:PrivateIpAddress,
LaunchTime:LaunchTime,
ImageId:ImageId
}' \
        --output table
}
