#!/bin/bash

#
# Shared numbered picker used by every module.
#
# Usage:
#   select_from_list "Choose Bucket" BUCKETS || return
#   echo "$SELECTED_ITEM"
#
# Prints a numbered list of the array's entries, prompts for a number and
# stores the chosen entry in SELECTED_ITEM (and its 0-based position in
# SELECTED_INDEX). Empty entries are ignored. Returns 1 when there is
# nothing to select or the input is invalid, so callers can safely do
# "select_from_list ... || return".
#
select_from_list() {

    local title="$1"
    local array_name="$2"
    local -a items=()
    local -a filtered=()
    local choice item i

    if [ -z "$title" ] || [ -z "$array_name" ]; then
        echo "[ERROR] select_from_list: title and array name required"
        return 1
    fi

    #
    # The array is resolved by name so callers can keep passing their
    # local arrays (bash locals are dynamically scoped).
    #
    eval "items=(\"\${$array_name[@]}\")"

    for item in "${items[@]}"; do
        [ -n "$item" ] && filtered+=("$item")
    done

    items=("${filtered[@]}")

    if [ ${#items[@]} -eq 0 ]; then
        echo ""
        echo "[INFO] Nothing to select"
        return 1
    fi

    echo ""
    echo "================================="
    echo "      $title"
    echo "================================="
    echo ""

    for i in "${!items[@]}"; do
        echo "$((i + 1))). ${items[$i]}"
    done

    echo ""

    read -r -p "$title (number): " choice

    if ! [[ "$choice" =~ ^[0-9]+$ ]] ||
       [ "$choice" -lt 1 ] ||
       [ "$choice" -gt "${#items[@]}" ]; then
        echo "[ERROR] Invalid selection"
        return 1
    fi

    SELECTED_INDEX=$((choice - 1))
    SELECTED_ITEM="${items[$SELECTED_INDEX]}"

    echo ""
    echo "[INFO] Selected: $SELECTED_ITEM"

    return 0
}
