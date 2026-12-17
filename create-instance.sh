#!/bin/bash
# Retry-launch an Always Free A1 instance until capacity is available.

# Required env: COMPARTMENT_ID SUBNET_ID IMAGE_ID ADS (space-separated AD names)
: "${COMPARTMENT_ID:?set COMPARTMENT_ID (tenancy OCID for the root compartment)}"
: "${SUBNET_ID:?set SUBNET_ID (public subnet OCID)}"
: "${IMAGE_ID:?set IMAGE_ID (Ubuntu aarch64 image OCID)}"
: "${ADS:?set ADS to space-separated availability domain names}"

# Optional env: SSH_KEY_FILE (public key), DISPLAY_NAME, OCPUS, MEMORY_GB, SLEEP_SECS
SSH_KEY_FILE="${SSH_KEY_FILE:-$HOME/.ssh/oci_lab.key.pub}"
DISPLAY_NAME="${DISPLAY_NAME:-enz-lab}"
OCPUS="${OCPUS:-2}"
MEMORY_GB="${MEMORY_GB:-12}"
SLEEP_SECS="${SLEEP_SECS:-120}"

read -ra AD_LIST <<< "$ADS"

while true; do
  for AD in "${AD_LIST[@]}"; do
    echo "$(date) trying $AD"
    out=$(oci --no-retry compute instance launch \
      --compartment-id "$COMPARTMENT_ID" \
      --availability-domain "$AD" \
      --shape VM.Standard.A1.Flex \
      --shape-config "{\"ocpus\": $OCPUS, \"memoryInGBs\": $MEMORY_GB}" \
      --subnet-id "$SUBNET_ID" \
      --image-id "$IMAGE_ID" \
      --assign-public-ip true \
      --ssh-authorized-keys-file "$SSH_KEY_FILE" \
      --display-name "$DISPLAY_NAME" 2>&1)
    [ $? -eq 0 ] && { echo "$out"; exit 0; }
    if echo "$out" | grep -qiE "out of (host )?capacity|OutOfHostCapacity|TooManyRequests|ServiceUnavailable|Max retries exceeded|Name or service not known|timed out"; then
      echo "  -> miss: $(echo "$out" | grep -E '"(code|message)"' | tr -s ' ' | tr '\n' ' ')"
    else echo "$out"; exit 1; fi
  done
  sleep "$SLEEP_SECS"
done
