#!/usr/bin/env bash
# Creates Fulcra's free Oracle Cloud server, retrying until Oracle has capacity.
# Run it in Oracle Cloud Shell (the >_ icon at the top of the Oracle console; it is already signed in):
#   curl -fsSL https://raw.githubusercontent.com/Mutalib3377/Fulcra/main/deploy/vps/oracle-create.sh -o oracle-create.sh && bash oracle-create.sh
#
# What it does, and only this (everything is Always Free):
#   1. Makes an SSH key in Cloud Shell (~/.ssh/fulcra) if there isn't one.
#   2. Creates a network once: fulcra-vcn, an internet gateway, a route to it and a public subnet.
#   3. Tries to create the server "fulcra" (Ubuntu 24.04, VM.Standard.A1.Flex) in every availability
#      domain: 2 OCPUs / 12 GB first, then 1 OCPU / 6 GB. Waits and tries again until one works.
#   4. Prints the public IP and the command to connect.
# It stops before doing anything if an Ampere server already exists (a second one could go over the
# free limit). Safe to run again: it reuses the key and network, and stops if "fulcra" exists.
# Cloud Shell closes after about 20 minutes without typing: reopen it and run the same command.
set -uo pipefail

NAME=fulcra
SHAPE=VM.Standard.A1.Flex
KEY=~/.ssh/fulcra
WAIT_SECONDS="${WAIT_SECONDS:-60}"
SIZES=('{"ocpus":2,"memoryInGBs":12}' '{"ocpus":1,"memoryInGBs":6}')

say() { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }

TENANCY="${OCI_TENANCY:-}"
if [ -z "$TENANCY" ]; then
  echo "Run this in Oracle Cloud Shell (OCI_TENANCY is not set)." >&2
  exit 1
fi

q() { oci "$@" --raw-output 2>/dev/null; }

# --- Stop if an Ampere server or "fulcra" already exists --------------------------------------
existing=$(q compute instance list --compartment-id "$TENANCY" --all \
  --query "data[?\"lifecycle-state\"!='TERMINATED' && \"lifecycle-state\"!='TERMINATING' && (shape=='$SHAPE' || \"display-name\"=='$NAME')].\"display-name\" | join(', ', @)")
if [ -n "$existing" ]; then
  say "A server already exists: $existing. Not creating another (it could go over the free limit)."
  say "Find it under Compute → Instances."
  exit 0
fi

# --- SSH key ---------------------------------------------------------------------------------
if [ ! -f "$KEY" ]; then
  say "Making an SSH key in Cloud Shell ($KEY)"
  mkdir -p ~/.ssh
  # Cloud Shell runs in FIPS mode, which refuses ed25519 keys: use RSA there.
  ssh-keygen -q -t ed25519 -N '' -C fulcra -f "$KEY" 2>/dev/null ||
    ssh-keygen -q -t rsa -b 4096 -N '' -C fulcra -f "$KEY"
fi
[ -f "$KEY.pub" ] || { say "Could not make the SSH key ($KEY.pub)."; exit 1; }

# --- Network (once) --------------------------------------------------------------------------
VCN=$(q network vcn list --compartment-id "$TENANCY" --display-name fulcra-vcn \
  --lifecycle-state AVAILABLE --query 'data[0].id')
if [ -z "$VCN" ] || [ "$VCN" = "null" ]; then
  say "Creating the network fulcra-vcn"
  VCN=$(q network vcn create --compartment-id "$TENANCY" --display-name fulcra-vcn \
    --cidr-blocks '["10.0.0.0/16"]' --dns-label fulcra --wait-for-state AVAILABLE --query 'data.id')
  [ -n "$VCN" ] || { say "Could not create the network."; exit 1; }
fi

IGW=$(q network internet-gateway list --compartment-id "$TENANCY" --vcn-id "$VCN" --query 'data[0].id')
if [ -z "$IGW" ] || [ "$IGW" = "null" ]; then
  say "Adding an internet gateway"
  IGW=$(q network internet-gateway create --compartment-id "$TENANCY" --vcn-id "$VCN" \
    --display-name fulcra-igw --is-enabled true --wait-for-state AVAILABLE --query 'data.id')
  [ -n "$IGW" ] || { say "Could not create the internet gateway."; exit 1; }
fi

RT=$(q network vcn get --vcn-id "$VCN" --query 'data."default-route-table-id"')
routes=$(q network route-table get --rt-id "$RT" --query 'length(data."route-rules")')
if [ "${routes:-0}" = "0" ]; then
  say "Sending internet traffic through the gateway"
  oci network route-table update --rt-id "$RT" --force \
    --route-rules "[{\"destination\":\"0.0.0.0/0\",\"destinationType\":\"CIDR_BLOCK\",\"networkEntityId\":\"$IGW\"}]" \
    >/dev/null || { say "Could not add the route."; exit 1; }
fi

SUBNET=$(q network subnet list --compartment-id "$TENANCY" --vcn-id "$VCN" \
  --display-name fulcra-public --query 'data[0].id')
if [ -z "$SUBNET" ] || [ "$SUBNET" = "null" ]; then
  say "Creating the public subnet"
  SUBNET=$(q network subnet create --compartment-id "$TENANCY" --vcn-id "$VCN" \
    --display-name fulcra-public --cidr-block 10.0.0.0/24 --dns-label public \
    --prohibit-public-ip-on-vnic false --wait-for-state AVAILABLE --query 'data.id')
  [ -n "$SUBNET" ] || { say "Could not create the subnet."; exit 1; }
fi

# --- Image and availability domains ---------------------------------------------------------
IMAGE=$(q compute image list --compartment-id "$TENANCY" --operating-system 'Canonical Ubuntu' \
  --operating-system-version '24.04' --shape "$SHAPE" --sort-by TIMECREATED --sort-order DESC --all \
  --query "data[?!contains(\"display-name\", 'Minimal')] | [0].id")
[ -n "$IMAGE" ] && [ "$IMAGE" != "null" ] || { say "Could not find the Ubuntu 24.04 image."; exit 1; }

mapfile -t ADS < <(q iam availability-domain list --compartment-id "$TENANCY" --query 'data[].name' | tr -d '[]", ' | grep -v '^$')
[ "${#ADS[@]}" -gt 0 ] || { say "Could not list availability domains."; exit 1; }

say "Ready. Trying every ${WAIT_SECONDS}s in: ${ADS[*]}. Leave this open (press Enter now and then)."

# --- Try until one works --------------------------------------------------------------------
round=0
while true; do
  round=$((round + 1))
  for size in "${SIZES[@]}"; do
    for ad in "${ADS[@]}"; do
      out=$(oci --no-retry compute instance launch --compartment-id "$TENANCY" --availability-domain "$ad" \
        --display-name "$NAME" --shape "$SHAPE" --shape-config "$size" --image-id "$IMAGE" \
        --subnet-id "$SUBNET" --assign-public-ip true --ssh-authorized-keys-file "$KEY.pub" \
        --query 'data.id' --raw-output 2>&1)
      if [[ "$out" == ocid1.instance.* ]]; then
        say "Created in $ad with $size. Waiting for it to start..."
        oci compute instance get --instance-id "$out" --wait-for-state RUNNING \
          --max-wait-seconds 900 >/dev/null 2>&1
        ip=$(q compute instance list-vnics --instance-id "$out" --query 'data[0]."public-ip"')
        echo
        say "Your server is running. Public IP: ${ip:-see Compute → Instances}"
        echo "Connect from this Cloud Shell with:"
        echo "  ssh -i $KEY ubuntu@${ip:-<PUBLIC_IP>}"
        exit 0
      fi
      if grep -qi 'capacity' <<<"$out"; then
        say "Round $round: no capacity in ${ad##*:} for $size"
      elif grep -qi 'TooManyRequests' <<<"$out"; then
        say "Oracle asked us to slow down; waiting a bit longer"
        sleep 60
      elif grep -qiE 'LimitExceeded|QuotaExceeded' <<<"$out"; then
        say "Oracle says this would go over the account's limits. Stopping. Details:"
        echo "$out" | head -20
        exit 1
      else
        say "Unexpected answer from Oracle. Stopping so nothing goes wrong. Details:"
        echo "$out" | head -20
        exit 1
      fi
      sleep 5
    done
  done
  sleep "$WAIT_SECONDS"
done
