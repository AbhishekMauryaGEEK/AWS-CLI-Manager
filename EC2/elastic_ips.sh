#!/bin/bash

#
# Elastic IP management.
#
# Addresses are always chosen from a numbered list; the allocation id is
# tracked internally so nobody has to look it up.
#

#
# load_elastic_ips <all|associated|unassociated>
#
# Prints tab separated rows: AllocationId, PublicIp, AssociationId, InstanceId
#
load_elastic_ips() {

    local query

    case "$1" in
        associated)
            query="Addresses[?AssociationId!=null].[AllocationId,PublicIp,AssociationId,InstanceId]"
            ;;
        unassociated)
            query="Addresses[?AssociationId==null].[AllocationId,PublicIp,AssociationId,InstanceId]"
            ;;
        *)
            query="Addresses[].[AllocationId,PublicIp,AssociationId,InstanceId]"
            ;;
    esac

    run_aws ec2 describe-addresses \
        --region "$AWS_REGION" \
        --query "$query" \
        --output text
}

#
# select_elastic_ip <all|associated|unassociated>
#
# Sets SELECTED_EIP (allocation id) and SELECTED_EIP_IP (public ip).
#
select_elastic_ip() {

    local filter="${1:-all}"
    local output alloc ip assoc instance
    local -a displays=()
    local -a ids=()
    local -a ips=()

    output=$(load_elastic_ips "$filter")

    if [ -z "$output" ]; then
        echo ""

        if [ "$filter" = "all" ]; then
            echo "[INFO] No elastic IPs found"
        else
            echo "[INFO] No $filter elastic IPs found"
        fi

        return 1
    fi

    while read -r alloc ip assoc instance; do
        [ -z "$alloc" ] && continue

        if [ -z "$assoc" ] || [ "$assoc" = "None" ]; then
            displays+=("$ip ($alloc) -> not associated")
        else
            if [ -z "$instance" ] || [ "$instance" = "None" ]; then
                instance="-"
            fi

            displays+=("$ip ($alloc) -> $instance")
        fi

        ids+=("$alloc")
        ips+=("$ip")
    done <<< "$output"

    select_from_list "Choose Elastic IP" "${displays[@]}" || return 1

    SELECTED_EIP="${ids[$SELECTED_INDEX]}"
    SELECTED_EIP_IP="${ips[$SELECTED_INDEX]}"

    return 0
}

list_elastic_ips() {

    echo ""

    run_aws ec2 describe-addresses \
        --region "$AWS_REGION" \
        --query "Addresses[].[PublicIp,AllocationId,InstanceId,AssociationId]" \
        --output table

    echo ""
    echo "Columns: Public IP | Allocation ID | Instance | Association ID"
}

allocate_elastic_ip() {

    local output ip alloc

    echo ""
    echo "===== ALLOCATE ELASTIC IP ====="
    echo ""
    echo "An Elastic IP is a static public address you can move"
    echo "between instances. It stays allocated until released."
    echo ""
    echo "[WARNING] Unattached addresses can be billed by AWS."
    echo ""

    read -r -p "Allocate a new Elastic IP? (y/n): " CONFIRM

    [ "$CONFIRM" != "y" ] && return

    echo ""
    echo "[INFO] Allocating Elastic IP..."

    if ! output=$(
        run_aws ec2 allocate-address \
            --region "$AWS_REGION" \
            --domain vpc \
            --query "[PublicIp,AllocationId]" \
            --output text
    ); then
        echo "[ERROR] Failed to allocate Elastic IP"
        return
    fi

    if [ -z "$output" ] || [ "$output" = "None" ]; then
        echo "[ERROR] Failed to allocate Elastic IP"
        return
    fi

    read -r ip alloc <<< "$output"

    echo ""
    echo "================================="
    echo "     ELASTIC IP ALLOCATED"
    echo "================================="
    echo "Public IP     : $ip"
    echo "Allocation ID : $alloc"
    echo "Region        : $AWS_REGION"
    echo "================================="
}

associate_elastic_ip() {

    echo ""
    echo "===== ASSOCIATE ELASTIC IP ====="
    echo ""

    select_elastic_ip unassociated || return

    echo ""
    echo "[INFO] Choose the instance to attach $SELECTED_EIP_IP to."

    select_instance || return

    echo ""
    echo "========== SUMMARY =========="
    echo "Elastic IP : $SELECTED_EIP_IP"
    echo "Allocation : $SELECTED_EIP"
    echo "Instance   : $INSTANCE_ID"
    echo "============================="
    echo ""

    read -r -p "Associate address? (y/n): " CONFIRM

    [ "$CONFIRM" != "y" ] && return

    echo ""
    echo "[INFO] Associating Elastic IP..."

    if ! run_aws ec2 associate-address \
        --region "$AWS_REGION" \
        --allocation-id "$SELECTED_EIP" \
        --instance-id "$INSTANCE_ID"
    then
        echo "[ERROR] Failed to associate Elastic IP"
        return
    fi

    echo ""
    echo "[OK] $SELECTED_EIP_IP is now associated with $INSTANCE_ID"
}

disassociate_elastic_ip() {

    local association_id

    echo ""
    echo "===== DISASSOCIATE ELASTIC IP ====="
    echo ""

    select_elastic_ip associated || return

    association_id=$(
        run_aws ec2 describe-addresses \
            --region "$AWS_REGION" \
            --allocation-ids "$SELECTED_EIP" \
            --query "Addresses[0].AssociationId" \
            --output text
    )

    if [ -z "$association_id" ] || [ "$association_id" = "None" ]; then
        echo "[ERROR] Could not find the current association"
        return
    fi

    echo ""
    echo "========== SUMMARY =========="
    echo "Elastic IP  : $SELECTED_EIP_IP"
    echo "Association : $association_id"
    echo "============================="
    echo ""

    read -r -p "Disassociate address? (y/n): " CONFIRM

    [ "$CONFIRM" != "y" ] && return

    echo ""
    echo "[INFO] Disassociating Elastic IP..."

    if ! run_aws ec2 disassociate-address \
        --region "$AWS_REGION" \
        --association-id "$association_id"
    then
        echo "[ERROR] Failed to disassociate Elastic IP"
        return
    fi

    echo ""
    echo "[OK] $SELECTED_EIP_IP is no longer associated"
}

release_elastic_ip() {

    local association_id

    echo ""
    echo "===== RELEASE ELASTIC IP ====="
    echo ""

    select_elastic_ip all || return

    association_id=$(
        run_aws ec2 describe-addresses \
            --region "$AWS_REGION" \
            --allocation-ids "$SELECTED_EIP" \
            --query "Addresses[0].AssociationId" \
            --output text
    )

    if [ -n "$association_id" ] && [ "$association_id" != "None" ]; then
        echo ""
        echo "[ERROR] Elastic IP is still associated with an instance"
        echo "[INFO] Disassociate it first, then release it."
        return
    fi

    echo ""
    read -r -p "Type RELEASE to continue: " CONFIRM

    if [ "$CONFIRM" != "RELEASE" ]; then
        echo "[INFO] Cancelled"
        return
    fi

    echo ""
    echo "[INFO] Releasing Elastic IP..."

    if ! run_aws ec2 release-address \
        --region "$AWS_REGION" \
        --allocation-id "$SELECTED_EIP"
    then
        echo "[ERROR] Failed to release Elastic IP"
        return
    fi

    echo ""
    echo "================================="
    echo "     ELASTIC IP RELEASED"
    echo "================================="
    echo "Public IP     : $SELECTED_EIP_IP"
    echo "Allocation ID : $SELECTED_EIP"
    echo "================================="
}
