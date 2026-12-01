#!/bin/bash

#
# EBS volume and snapshot management.
#
# Volumes are chosen from a numbered list; attach/detach/delete never ask
# for a vol-xxxxxxxx id.
#

#
# load_volumes <all|available|attached>
#
load_volumes() {

    local query

    case "$1" in
        available)
            query="Volumes[?State=='available'].[VolumeId,Size,VolumeType,State,Attachments[0].InstanceId,Attachments[0].Device]"
            ;;
        attached)
            query="Volumes[?Attachments[0].InstanceId!=null].[VolumeId,Size,VolumeType,State,Attachments[0].InstanceId,Attachments[0].Device]"
            ;;
        *)
            query="Volumes[].[VolumeId,Size,VolumeType,State,Attachments[0].InstanceId,Attachments[0].Device]"
            ;;
    esac

    run_aws ec2 describe-volumes \
        --region "$AWS_REGION" \
        --query "$query" \
        --output text
}

#
# select_volume <all|available|attached>
#
# Sets SELECTED_VOLUME.
#
select_volume() {

    local filter="${1:-all}"
    local output id size type state instance device
    local -a displays=()
    local -a ids=()

    output=$(load_volumes "$filter")

    if [ -z "$output" ]; then
        echo ""

        if [ "$filter" = "all" ]; then
            echo "[INFO] No volumes found"
        else
            echo "[INFO] No $filter volumes found"
        fi

        return 1
    fi

    while read -r id size type state instance device; do
        [ -z "$id" ] && continue

        if [ -z "$instance" ] || [ "$instance" = "None" ]; then
            displays+=("$id (${size}GB $type, $state) -> unattached")
        else
            displays+=("$id (${size}GB $type, $state) -> $instance $device")
        fi

        ids+=("$id")
    done <<< "$output"

    select_from_list "Choose Volume" "${displays[@]}" || return 1

    SELECTED_VOLUME="${ids[$SELECTED_INDEX]}"

    return 0
}

list_volumes() {

    echo ""

    run_aws ec2 describe-volumes \
        --region "$AWS_REGION" \
        --query "Volumes[].[VolumeId,Size,VolumeType,State,AvailabilityZone,Attachments[0].InstanceId]" \
        --output table

    echo ""
    echo "Columns: Volume ID | Size (GB) | Type | State | AZ | Instance"
}

create_volume() {

    local volume_type iops volume_name volume_id
    local -a create_args=()

    echo ""
    echo "===== CREATE VOLUME ====="
    echo ""

    read -r -p "Availability Zone [${AWS_REGION}a]: " AZ

    AZ="${AZ:-${AWS_REGION}a}"

    if ! [[ "$AZ" =~ ^[a-z]{2}-[a-z]+-[0-9]+[a-z]$ ]]; then
        echo "[ERROR] Invalid availability zone, e.g. ${AWS_REGION}a"
        return
    fi

    echo ""
    read -r -p "Size in GB [8]: " SIZE

    SIZE="${SIZE:-8}"

    if ! [[ "$SIZE" =~ ^[0-9]+$ ]] || [ "$SIZE" -lt 1 ]; then
        echo "[ERROR] Size must be a positive number of GB"
        return
    fi

    echo ""
    echo "Volume Type"
    echo "1) gp3 (general purpose, recommended)"
    echo "2) gp2 (general purpose, older)"
    echo "3) io2 (high performance)"
    echo ""

    read -r -p "Choice [1]: " TYPE_CHOICE

    case "${TYPE_CHOICE:-1}" in
        1) volume_type="gp3" ;;
        2) volume_type="gp2" ;;
        3) volume_type="io2" ;;
        *)
            echo "[ERROR] Invalid volume type"
            return
            ;;
    esac

    if [ "$volume_type" = "io2" ]; then
        echo ""
        read -r -p "Provisioned IOPS [3000]: " iops

        iops="${iops:-3000}"

        if ! [[ "$iops" =~ ^[0-9]+$ ]]; then
            echo "[ERROR] IOPS must be a number"
            return
        fi

        create_args+=(--iops "$iops")
    fi

    echo ""
    read -r -p "Name tag (optional): " volume_name

    echo ""
    echo "========== SUMMARY =========="
    echo "Size   : ${SIZE}GB"
    echo "Type   : $volume_type"
    [ -n "$iops" ] && echo "IOPS   : $iops"
    echo "AZ     : $AZ"
    [ -n "$volume_name" ] && echo "Name   : $volume_name"
    echo "Region : $AWS_REGION"
    echo "============================="
    echo ""

    read -r -p "Create volume? (y/n): " CONFIRM

    [ "$CONFIRM" != "y" ] && return

    echo ""
    echo "[INFO] Creating volume..."

    if ! volume_id=$(
        run_aws ec2 create-volume \
            --region "$AWS_REGION" \
            --availability-zone "$AZ" \
            --size "$SIZE" \
            --volume-type "$volume_type" \
            "${create_args[@]}" \
            --tag-specifications "ResourceType=volume,Tags=[{Key=Name,Value=${volume_name:-$volume_type-volume}}]" \
            --query "VolumeId" \
            --output text
    ); then
        echo "[ERROR] Failed to create volume"
        return
    fi

    if [ -z "$volume_id" ] || [ "$volume_id" = "None" ]; then
        echo "[ERROR] Failed to create volume"
        return
    fi

    echo ""
    echo "================================="
    echo "       VOLUME CREATED"
    echo "================================="
    echo "Volume ID : $volume_id"
    echo "Size      : ${SIZE}GB"
    echo "Type      : $volume_type"
    echo "AZ        : $AZ"
    echo "================================="
    echo ""
    echo "[INFO] Attach it to an instance from the EBS menu."
}

attach_volume() {

    local device

    echo ""
    echo "===== ATTACH VOLUME ====="
    echo ""

    select_volume available || return

    echo ""
    echo "[INFO] Choose the instance to attach $SELECTED_VOLUME to."

    select_instance || return

    echo ""
    read -r -p "Device name [/dev/sdf]: " DEVICE

    DEVICE="${DEVICE:-/dev/sdf}"

    if ! [[ "$DEVICE" =~ ^/dev/[a-z]{2,3}$ ]]; then
        echo "[ERROR] Device must look like /dev/sdf"
        return
    fi

    echo ""
    echo "========== SUMMARY =========="
    echo "Volume   : $SELECTED_VOLUME"
    echo "Instance : $INSTANCE_ID"
    echo "Device   : $DEVICE"
    echo "============================="
    echo ""

    read -r -p "Attach volume? (y/n): " CONFIRM

    [ "$CONFIRM" != "y" ] && return

    echo ""
    echo "[INFO] Attaching volume..."

    if ! run_aws ec2 attach-volume \
        --region "$AWS_REGION" \
        --volume-id "$SELECTED_VOLUME" \
        --instance-id "$INSTANCE_ID" \
        --device "$DEVICE"
    then
        echo "[ERROR] Failed to attach volume"
        return
    fi

    echo ""
    echo "[OK] $SELECTED_VOLUME attached to $INSTANCE_ID as $DEVICE"
}

detach_volume() {

    echo ""
    echo "===== DETACH VOLUME ====="
    echo ""

    select_volume attached || return

    echo ""
    read -r -p "Type DETACH to confirm: " CONFIRM

    [ "$CONFIRM" != "DETACH" ] && return

    echo ""
    echo "[INFO] Detaching volume..."

    if ! run_aws ec2 detach-volume \
        --region "$AWS_REGION" \
        --volume-id "$SELECTED_VOLUME"
    then
        echo "[ERROR] Failed to detach volume"
        return
    fi

    echo ""
    echo "[OK] Detach requested for $SELECTED_VOLUME"
}

delete_volume() {

    echo ""
    echo "===== DELETE VOLUME ====="
    echo ""

    select_volume available || return

    echo ""
    echo "WARNING: The data on this volume is lost permanently."
    echo ""

    read -r -p "Type DELETE to continue: " CONFIRM

    [ "$CONFIRM" != "DELETE" ] && return

    echo ""
    echo "[INFO] Deleting volume..."

    if ! run_aws ec2 delete-volume \
        --region "$AWS_REGION" \
        --volume-id "$SELECTED_VOLUME"
    then
        echo "[ERROR] Failed to delete volume"
        return
    fi

    echo ""
    echo "================================="
    echo "       VOLUME DELETED"
    echo "================================="
    echo "Volume ID : $SELECTED_VOLUME"
    echo "================================="
}

select_snapshot() {

    local output id volume size started state
    local -a displays=()
    local -a ids=()

    output=$(
        run_aws ec2 describe-snapshots \
            --region "$AWS_REGION" \
            --owner-ids self \
            --query "Snapshots[].[SnapshotId,VolumeId,VolumeSize,StartTime,State]" \
            --output text
    )

    if [ -z "$output" ]; then
        echo ""
        echo "[INFO] No snapshots found"
        return 1
    fi

    while read -r id volume size started state; do
        [ -z "$id" ] && continue

        displays+=("$id (${size}GB from $volume, ${started%T*})")
        ids+=("$id")
    done <<< "$output"

    select_from_list "Choose Snapshot" "${displays[@]}" || return 1

    SELECTED_SNAPSHOT="${ids[$SELECTED_INDEX]}"

    return 0
}

list_snapshots() {

    echo ""

    run_aws ec2 describe-snapshots \
        --region "$AWS_REGION" \
        --owner-ids self \
        --query "Snapshots[].[SnapshotId,VolumeId,VolumeSize,State,StartTime]" \
        --output table

    echo ""
    echo "Columns: Snapshot ID | Volume | Size (GB) | State | Started"
}

create_snapshot() {

    local snapshot_id

    echo ""
    echo "===== CREATE SNAPSHOT ====="
    echo ""

    select_volume all || return

    echo ""
    read -r -p "Description [AWS Manager snapshot of $SELECTED_VOLUME]: " SNAP_DESC

    SNAP_DESC="${SNAP_DESC:-AWS Manager snapshot of $SELECTED_VOLUME}"

    echo ""
    echo "========== SUMMARY =========="
    echo "Volume      : $SELECTED_VOLUME"
    echo "Description : $SNAP_DESC"
    echo "============================="
    echo ""

    read -r -p "Create snapshot? (y/n): " CONFIRM

    [ "$CONFIRM" != "y" ] && return

    echo ""
    echo "[INFO] Creating snapshot..."

    if ! snapshot_id=$(
        run_aws ec2 create-snapshot \
            --region "$AWS_REGION" \
            --volume-id "$SELECTED_VOLUME" \
            --description "$SNAP_DESC" \
            --query "SnapshotId" \
            --output text
    ); then
        echo "[ERROR] Failed to create snapshot"
        return
    fi

    if [ -z "$snapshot_id" ] || [ "$snapshot_id" = "None" ]; then
        echo "[ERROR] Failed to create snapshot"
        return
    fi

    echo ""
    echo "================================="
    echo "      SNAPSHOT CREATING"
    echo "================================="
    echo "Snapshot ID : $snapshot_id"
    echo "Volume      : $SELECTED_VOLUME"
    echo "================================="
    echo ""
    echo "[INFO] Snapshots finish in the background; check \"List Snapshots\"."
}

delete_snapshot() {

    echo ""
    echo "===== DELETE SNAPSHOT ====="
    echo ""

    select_snapshot || return

    echo ""
    read -r -p "Type DELETE to continue: " CONFIRM

    [ "$CONFIRM" != "DELETE" ] && return

    echo ""
    echo "[INFO] Deleting snapshot..."

    if ! run_aws ec2 delete-snapshot \
        --region "$AWS_REGION" \
        --snapshot-id "$SELECTED_SNAPSHOT"
    then
        echo "[ERROR] Failed to delete snapshot"
        return
    fi

    echo ""
    echo "================================="
    echo "      SNAPSHOT DELETED"
    echo "================================="
    echo "Snapshot ID : $SELECTED_SNAPSHOT"
    echo "================================="
}
