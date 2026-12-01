#!/bin/bash

#
# Security Group management.
#
# Every operation that needs a group uses the numbered picker, so the
# operator never has to copy a sg-xxxxxxxx id out of the listing.
#

select_security_group() {

    local output id name vpc
    local -a displays=()
    local -a ids=()

    output=$(
        run_aws ec2 describe-security-groups \
            --region "$AWS_REGION" \
            --query "SecurityGroups[].[GroupId,GroupName,VpcId]" \
            --output text
    )

    if [ -z "$output" ]; then
        echo "[ERROR] No security groups found"
        return 1
    fi

    while read -r id name vpc; do
        [ -z "$id" ] && continue

        [ "$vpc" = "None" ] && vpc="-"

        displays+=("$name ($id, $vpc)")
        ids+=("$id")
    done <<< "$output"

    select_from_list "Choose Security Group" "${displays[@]}" || return 1

    SELECTED_SG="${ids[$SELECTED_INDEX]}"

    return 0
}

list_security_groups() {

    echo ""

    run_aws ec2 describe-security-groups \
        --region "$AWS_REGION" \
        --query "SecurityGroups[].[GroupId,GroupName,VpcId,length(IpPermissions)]" \
        --output table

    echo ""
    echo "Columns: Group ID | Name | VPC | Inbound Rules"
}

create_security_group() {

    local default_vpc sg_id

    echo ""
    echo "===== CREATE SECURITY GROUP ====="
    echo ""

    read -r -p "Security Group Name: " SG_NAME

    if [ -z "$SG_NAME" ]; then
        echo "[ERROR] Group name is required"
        return
    fi

    echo ""
    read -r -p "Description [AWS Manager Security Group]: " SG_DESC

    SG_DESC="${SG_DESC:-AWS Manager Security Group}"

    default_vpc=$(
        run_aws ec2 describe-vpcs \
            --region "$AWS_REGION" \
            --filters Name=isDefault,Values=true \
            --query "Vpcs[0].VpcId" \
            --output text
    )

    [ "$default_vpc" = "None" ] && default_vpc=""

    echo ""
    read -r -p "VPC ID [${default_vpc:-required}]: " VPC_ID

    VPC_ID="${VPC_ID:-$default_vpc}"

    if [ -z "$VPC_ID" ]; then
        echo "[ERROR] VPC ID is required"
        return
    fi

    echo ""
    echo "========== SUMMARY =========="
    echo "Name        : $SG_NAME"
    echo "Description : $SG_DESC"
    echo "VPC         : $VPC_ID"
    echo "Region      : $AWS_REGION"
    echo "============================="
    echo ""

    read -r -p "Create security group? (y/n): " CONFIRM

    [ "$CONFIRM" != "y" ] && return

    echo ""
    echo "[INFO] Creating security group..."

    if ! sg_id=$(
        run_aws ec2 create-security-group \
            --region "$AWS_REGION" \
            --group-name "$SG_NAME" \
            --description "$SG_DESC" \
            --vpc-id "$VPC_ID" \
            --query "GroupId" \
            --output text
    ); then
        echo "[ERROR] Failed to create security group"
        return
    fi

    if [ -z "$sg_id" ] || [ "$sg_id" = "None" ]; then
        echo "[ERROR] Failed to create security group"
        return
    fi

    echo ""
    echo "================================="
    echo "     SECURITY GROUP CREATED"
    echo "================================="
    echo "Group ID    : $sg_id"
    echo "Name        : $SG_NAME"
    echo "VPC         : $VPC_ID"
    echo "Region      : $AWS_REGION"
    echo "================================="
    echo ""
    echo "[INFO] No inbound rules yet. Use \"Add Inbound Rule\" to open ports."
}

#
# valid_cidr <cidr> - true when the value is a plausible IPv4 CIDR.
#
valid_cidr() {

    local cidr="$1"
    local ip prefix octet
    local -a octets=()

    [[ "$cidr" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}/[0-9]{1,2}$ ]] || return 1

    ip="${cidr%/*}"
    prefix="${cidr#*/}"

    [ "$prefix" -le 32 ] || return 1

    IFS='.' read -r -a octets <<< "$ip"

    for octet in "${octets[@]}"; do
        [ "$octet" -le 255 ] || return 1
    done

    return 0
}

authorize_ingress() {

    local from_port to_port cidr permission

    echo ""
    echo "===== ADD INBOUND RULE ====="
    echo ""

    select_security_group || return

    echo ""
    echo "Protocol"
    echo "1) tcp"
    echo "2) udp"
    echo "3) icmp (ping)"
    echo ""

    read -r -p "Choice [1]: " PROTO_CHOICE

    case "${PROTO_CHOICE:-1}" in
        1) PROTOCOL="tcp" ;;
        2) PROTOCOL="udp" ;;
        3) PROTOCOL="icmp" ;;
        *)
            echo "[ERROR] Invalid protocol"
            return
            ;;
    esac

    if [ "$PROTOCOL" = "icmp" ]; then
        from_port="-1"
        to_port="-1"
    else
        echo ""
        read -r -p "Port or range (e.g. 22 or 8000-8100): " PORTS

        if [[ "$PORTS" =~ ^[0-9]+$ ]]; then
            from_port="$PORTS"
            to_port="$PORTS"
        elif [[ "$PORTS" =~ ^[0-9]+-[0-9]+$ ]]; then
            from_port="${PORTS%-*}"
            to_port="${PORTS#*-}"
        else
            echo "[ERROR] Enter a port (22) or a range (8000-8100)"
            return
        fi
    fi

    echo ""
    read -r -p "Source CIDR [0.0.0.0/0]: " CIDR

    CIDR="${CIDR:-0.0.0.0/0}"

    if ! valid_cidr "$CIDR"; then
        echo "[ERROR] Enter a valid IPv4 CIDR, e.g. 203.0.113.4/32"
        return
    fi

    permission="IpProtocol=$PROTOCOL,IpRanges=[{CidrIp=$CIDR}]"

    if [ "$PROTOCOL" != "icmp" ]; then
        permission="IpProtocol=$PROTOCOL,FromPort=$from_port,ToPort=$to_port,IpRanges=[{CidrIp=$CIDR}]"
    fi

    echo ""
    echo "========== SUMMARY =========="
    echo "Group    : $SELECTED_SG"
    echo "Protocol : $PROTOCOL"
    echo "Ports    : $from_port-$to_port"
    echo "Source   : $CIDR"
    echo "============================="

    if [ "$CIDR" = "0.0.0.0/0" ]; then
        echo ""
        echo "[WARNING] 0.0.0.0/0 exposes this port to the whole internet."
    fi

    echo ""
    read -r -p "Add rule? (y/n): " CONFIRM

    [ "$CONFIRM" != "y" ] && return

    echo ""
    echo "[INFO] Adding inbound rule..."

    if ! run_aws ec2 authorize-security-group-ingress \
        --region "$AWS_REGION" \
        --group-id "$SELECTED_SG" \
        --ip-permissions "$permission"
    then
        echo "[ERROR] Failed to add rule"
        return
    fi

    echo ""
    echo "[OK] Inbound rule added"
}

revoke_ingress() {

    local output proto from to cidr permission
    local -a displays=()
    local -a protos=()
    local -a froms=()
    local -a tos=()
    local -a cidrs=()

    echo ""
    echo "===== REMOVE INBOUND RULE ====="
    echo ""

    select_security_group || return

    output=$(
        run_aws ec2 describe-security-groups \
            --region "$AWS_REGION" \
            --group-ids "$SELECTED_SG" \
            --query "SecurityGroups[0].IpPermissions[].{Proto:IpProtocol,From:FromPort,To:ToPort,Cidr:IpRanges[0].CidrIp}" \
            --output text
    )

    while read -r proto from to cidr; do
        [ -z "$proto" ] && continue

        #
        # Rules whose source is another security group have no CIDR and
        # are managed from the AWS console instead.
        #
        [ "$cidr" = "None" ] && continue

        displays+=("$proto ${from}-${to} from $cidr")
        protos+=("$proto")
        froms+=("$from")
        tos+=("$to")
        cidrs+=("$cidr")
    done <<< "$output"

    select_from_list "Choose Rule" "${displays[@]}" || return

    proto="${protos[$SELECTED_INDEX]}"
    from="${froms[$SELECTED_INDEX]}"
    to="${tos[$SELECTED_INDEX]}"
    cidr="${cidrs[$SELECTED_INDEX]}"

    permission="IpProtocol=$proto,IpRanges=[{CidrIp=$cidr}]"

    if [ "$from" != "None" ] && [ "$to" != "None" ]; then
        permission="IpProtocol=$proto,FromPort=$from,ToPort=$to,IpRanges=[{CidrIp=$cidr}]"
    fi

    echo ""
    echo "========== SUMMARY =========="
    echo "Group    : $SELECTED_SG"
    echo "Rule     : $proto $from-$to from $cidr"
    echo "============================="
    echo ""

    read -r -p "Remove rule? (y/n): " CONFIRM

    [ "$CONFIRM" != "y" ] && return

    echo ""
    echo "[INFO] Removing inbound rule..."

    if ! run_aws ec2 revoke-security-group-ingress \
        --region "$AWS_REGION" \
        --group-id "$SELECTED_SG" \
        --ip-permissions "$permission"
    then
        echo "[ERROR] Failed to remove rule"
        return
    fi

    echo ""
    echo "[OK] Inbound rule removed"
}

delete_security_group() {

    echo ""
    echo "===== DELETE SECURITY GROUP ====="
    echo ""

    select_security_group || return

    echo ""
    read -r -p "Type DELETE to continue: " CONFIRM

    if [ "$CONFIRM" != "DELETE" ]; then
        echo "[INFO] Cancelled"
        return
    fi

    echo ""
    echo "[INFO] Deleting security group..."

    if ! run_aws ec2 delete-security-group \
        --region "$AWS_REGION" \
        --group-id "$SELECTED_SG"
    then
        echo "[ERROR] Failed to delete security group"
        echo "[INFO] A group still used by an instance or another group cannot be deleted."
        return
    fi

    echo ""
    echo "================================="
    echo "     SECURITY GROUP DELETED"
    echo "================================="
    echo "Group ID : $SELECTED_SG"
    echo "================================="
}
