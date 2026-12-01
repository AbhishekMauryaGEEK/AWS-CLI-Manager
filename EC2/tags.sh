#!/bin/bash

#
# Tag management for EC2 resources.
#
# The resource is picked from a numbered list per type, and tag keys are
# picked the same way, so no ARN or resource id has to be typed.
#

#
# load_tag_resources <instance|volume|security-group|subnet|vpc>
#
# Prints tab separated rows: resource id, display name.
#
load_tag_resources() {

    case "$1" in
        instance)
            run_aws ec2 describe-instances \
                --region "$AWS_REGION" \
                --query "Reservations[].Instances[].[InstanceId,Tags[?Key=='Name']|[0].Value]" \
                --output text
            ;;
        volume)
            run_aws ec2 describe-volumes \
                --region "$AWS_REGION" \
                --query "Volumes[].[VolumeId,Tags[?Key=='Name']|[0].Value]" \
                --output text
            ;;
        security-group)
            run_aws ec2 describe-security-groups \
                --region "$AWS_REGION" \
                --query "SecurityGroups[].[GroupId,GroupName]" \
                --output text
            ;;
        subnet)
            run_aws ec2 describe-subnets \
                --region "$AWS_REGION" \
                --query "Subnets[].[SubnetId,Tags[?Key=='Name']|[0].Value]" \
                --output text
            ;;
        vpc)
            run_aws ec2 describe-vpcs \
                --region "$AWS_REGION" \
                --query "Vpcs[].[VpcId,Tags[?Key=='Name']|[0].Value]" \
                --output text
            ;;
        *)
            return 1
            ;;
    esac
}

#
# select_ec2_resource
# Sets SELECTED_RESOURCE_ID.
#
select_ec2_resource() {

    local output id name
    local -a displays=()
    local -a ids=()

    echo ""
    echo "Resource Type"
    echo "1) Instance"
    echo "2) Volume"
    echo "3) Security Group"
    echo "4) Subnet"
    echo "5) VPC"
    echo ""

    read -r -p "Choice [1]: " TYPE_CHOICE

    case "${TYPE_CHOICE:-1}" in
        1) RESOURCE_TYPE="instance" ;;
        2) RESOURCE_TYPE="volume" ;;
        3) RESOURCE_TYPE="security-group" ;;
        4) RESOURCE_TYPE="subnet" ;;
        5) RESOURCE_TYPE="vpc" ;;
        *)
            echo "[ERROR] Invalid resource type"
            return 1
            ;;
    esac

    output=$(load_tag_resources "$RESOURCE_TYPE")

    if [ -z "$output" ]; then
        echo ""
        echo "[INFO] No $RESOURCE_TYPE resources found"
        return 1
    fi

    while read -r id name; do
        [ -z "$id" ] && continue

        if [ -z "$name" ] || [ "$name" = "None" ]; then
            displays+=("$id")
        else
            displays+=("$name ($id)")
        fi

        ids+=("$id")
    done <<< "$output"

    select_from_list "Choose $RESOURCE_TYPE" "${displays[@]}" || return 1

    SELECTED_RESOURCE_ID="${ids[$SELECTED_INDEX]}"

    return 0
}

list_tags() {

    local output

    echo ""
    echo "===== TAGS ====="
    echo ""

    select_ec2_resource || return

    output=$(
        run_aws ec2 describe-tags \
            --region "$AWS_REGION" \
            --filters Name=resource-id,Values="$SELECTED_RESOURCE_ID" \
            --query "Tags[].[Key,Value]" \
            --output table
    )

    echo ""

    if [ -z "$output" ]; then
        echo "[INFO] No tags on $SELECTED_RESOURCE_ID"
        return
    fi

    echo "$output"
}

add_tag() {

    echo ""
    echo "===== ADD TAG ====="
    echo ""

    select_ec2_resource || return

    echo ""
    read -r -p "Tag Key: " TAG_KEY

    if [ -z "$TAG_KEY" ]; then
        echo "[ERROR] Tag key is required"
        return
    fi

    if ! [[ "$TAG_KEY" =~ ^[A-Za-z0-9_.:/-]+$ ]]; then
        echo "[ERROR] Tag key may only contain letters, numbers and _ . : / -"
        return
    fi

    read -r -p "Tag Value: " TAG_VALUE

    echo ""
    echo "========== SUMMARY =========="
    echo "Resource : $SELECTED_RESOURCE_ID"
    echo "Key      : $TAG_KEY"
    echo "Value    : ${TAG_VALUE:--}"
    echo "============================="
    echo ""

    read -r -p "Add tag? (y/n): " CONFIRM

    [ "$CONFIRM" != "y" ] && return

    echo ""
    echo "[INFO] Adding tag..."

    if ! run_aws ec2 create-tags \
        --region "$AWS_REGION" \
        --resources "$SELECTED_RESOURCE_ID" \
        --tags "Key=$TAG_KEY,Value=$TAG_VALUE"
    then
        echo "[ERROR] Failed to add tag"
        return
    fi

    echo ""
    echo "[OK] $TAG_KEY set on $SELECTED_RESOURCE_ID"
}

remove_tag() {

    local keys_output
    local -a keys=()

    echo ""
    echo "===== REMOVE TAG ====="
    echo ""

    select_ec2_resource || return

    keys_output=$(
        run_aws ec2 describe-tags \
            --region "$AWS_REGION" \
            --filters Name=resource-id,Values="$SELECTED_RESOURCE_ID" \
            --query "Tags[].Key" \
            --output text | tr '\t' '\n'
    )

    if [ -z "$keys_output" ]; then
        echo ""
        echo "[INFO] No tags on $SELECTED_RESOURCE_ID"
        return
    fi

    mapfile -t keys <<< "$keys_output"

    select_from_list "Choose Tag Key" "${keys[@]}" || return

    echo ""
    read -r -p "Remove tag \"$SELECTED_ITEM\"? (y/n): " CONFIRM

    [ "$CONFIRM" != "y" ] && return

    echo ""
    echo "[INFO] Removing tag..."

    if ! run_aws ec2 delete-tags \
        --region "$AWS_REGION" \
        --resources "$SELECTED_RESOURCE_ID" \
        --tags "Key=$SELECTED_ITEM"
    then
        echo "[ERROR] Failed to remove tag"
        return
    fi

    echo ""
    echo "[OK] $SELECTED_ITEM removed from $SELECTED_RESOURCE_ID"
}
