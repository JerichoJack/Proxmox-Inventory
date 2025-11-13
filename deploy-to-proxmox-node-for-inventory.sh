#!/bin/bash
#
# Proxmox Node Inventory Collection Script
# Generates structured inventory data for a single Proxmox node
# Output: /tmp/proxmox-inventory-<hostname>.txt
#

# Get hostname for output file
HOSTNAME=$(hostname -s)
OUTPUT="/tmp/proxmox-inventory-${HOSTNAME}.txt"

# Clear previous output
> "$OUTPUT"

echo "=== COLLECTION START ===" >> "$OUTPUT"
echo "TIMESTAMP: $(date '+%Y-%m-%d %H:%M:%S')" >> "$OUTPUT"
echo "" >> "$OUTPUT"

# System Information
echo "=== SYSTEM INFO ===" >> "$OUTPUT"
echo "FQDN: $(hostname -f)" >> "$OUTPUT"
echo "Hostname: $(hostname -s)" >> "$OUTPUT"
hostnamectl status | head -12 >> "$OUTPUT"
echo "" >> "$OUTPUT"

# Hardware Info
echo "=== HARDWARE INFO ===" >> "$OUTPUT"
echo "CPU Info:" >> "$OUTPUT"
lscpu | grep -E 'Model name|Socket|Core|Thread|CPU\(s\)' >> "$OUTPUT"
echo "" >> "$OUTPUT"
echo "Memory Info:" >> "$OUTPUT"
free -h >> "$OUTPUT"
echo "" >> "$OUTPUT"
echo "Disk Usage:" >> "$OUTPUT"
df -h | grep -E '^/dev|Filesystem' >> "$OUTPUT"
echo "" >> "$OUTPUT"
echo "Load Average:" >> "$OUTPUT"
cat /proc/loadavg >> "$OUTPUT"
echo "" >> "$OUTPUT"
if command -v sensors &>/dev/null; then
    echo "Temperature Sensors:" >> "$OUTPUT"
    sensors >> "$OUTPUT"
else
    echo "No temperature sensors available" >> "$OUTPUT"
fi
echo "" >> "$OUTPUT"

# Network Information
echo "=== NETWORK ===" >> "$OUTPUT"
ip -4 addr show | grep "inet " | awk '{print $2, $NF}' | while read line; do
    echo "IP: $line" >> "$OUTPUT"
done
echo "" >> "$OUTPUT"

echo "Network Interfaces and MACs:" >> "$OUTPUT"
ip -o link show | awk -F': ' '{print $2}' | while read iface; do
    mac=$(cat /sys/class/net/$iface/address 2>/dev/null)
    echo "Interface: $iface, MAC: $mac" >> "$OUTPUT"
done
echo "" >> "$OUTPUT"

# Uptime
echo "=== UPTIME ===" >> "$OUTPUT"
uptime -p >> "$OUTPUT"
echo "" >> "$OUTPUT"

# Proxmox Version
echo "=== PROXMOX VERSION ===" >> "$OUTPUT"
pveversion | head -1 >> "$OUTPUT"
echo "" >> "$OUTPUT"

# Cluster Status
echo "=== CLUSTER STATUS ===" >> "$OUTPUT"
if pvecm status &>/dev/null; then
    pvecm status | head -10 >> "$OUTPUT"
else
    echo "Standalone (not part of a cluster)" >> "$OUTPUT"
fi
echo "" >> "$OUTPUT"

# Storage Configuration
echo "=== STORAGE CONFIGURATION ===" >> "$OUTPUT"
if [ -f /etc/pve/storage.cfg ]; then
    cat /etc/pve/storage.cfg >> "$OUTPUT"
else
    echo "No storage.cfg found" >> "$OUTPUT"
fi
echo "" >> "$OUTPUT"

# Storage Status
echo "=== STORAGE STATUS ===" >> "$OUTPUT"
pvesm status 2>&1 >> "$OUTPUT"
echo "" >> "$OUTPUT"

echo "=== STORAGE USAGE (df -h) ===" >> "$OUTPUT"
df -h | grep -E '^/dev|Filesystem' >> "$OUTPUT"
echo "" >> "$OUTPUT"

# CIFS Issues Detection
echo "=== CIFS ISSUES ===" >> "$OUTPUT"
if pvesm status 2>&1 | grep -q "NT_STATUS_ACCESS_DENIED"; then
    echo "DETECTED: NT_STATUS_ACCESS_DENIED" >> "$OUTPUT"
    pvesm status 2>&1 | grep -B1 "NT_STATUS_ACCESS_DENIED" >> "$OUTPUT"
else
    echo "No CIFS authentication issues detected" >> "$OUTPUT"
fi
echo "" >> "$OUTPUT"

# CIFS in fstab
echo "=== CIFS IN FSTAB ===" >> "$OUTPUT"
if grep -i cifs /etc/fstab 2>/dev/null; then
    grep -i cifs /etc/fstab >> "$OUTPUT"
else
    echo "No CIFS entries in fstab" >> "$OUTPUT"
fi
echo "" >> "$OUTPUT"

# Active CIFS Mounts
echo "=== ACTIVE CIFS MOUNTS ===" >> "$OUTPUT"
if mount -t cifs 2>/dev/null | grep -q cifs; then
    mount -t cifs 2>/dev/null | sed 's/password=[^,]*/password=*****/' >> "$OUTPUT"
else
    echo "No active CIFS mounts" >> "$OUTPUT"
fi
echo "" >> "$OUTPUT"

# Virtual Machines
echo "=== VIRTUAL MACHINES ===" >> "$OUTPUT"
if qm list 2>/dev/null | tail -n +2 | grep -q .; then
    qm list 2>/dev/null >> "$OUTPUT"
else
    echo "No VMs found" >> "$OUTPUT"
fi
echo "" >> "$OUTPUT"

# LXC Containers List
echo "=== LXC CONTAINERS ===" >> "$OUTPUT"
if pct list 2>/dev/null | tail -n +2 | grep -q .; then
    pct list 2>/dev/null >> "$OUTPUT"
else
    echo "No LXCs found" >> "$OUTPUT"
fi
echo "" >> "$OUTPUT"

# LXC Container Configurations
echo "=== LXC CONFIGURATIONS ===" >> "$OUTPUT"
LXC_IDS=$(pct list 2>/dev/null | awk 'NR>1 {print $1}')
if [ -n "$LXC_IDS" ]; then
    for id in $LXC_IDS; do
        echo "--- LXC $id ---" >> "$OUTPUT"
        pct config "$id" 2>&1 >> "$OUTPUT"
        echo "LXC Resource Usage:" >> "$OUTPUT"
        pct exec "$id" -- cat /proc/meminfo | grep MemTotal >> "$OUTPUT"
        pct exec "$id" -- cat /proc/cpuinfo | grep 'model name' | head -1 >> "$OUTPUT"
        pct exec "$id" -- df -h | grep -E '^/dev|Filesystem' >> "$OUTPUT"
        echo "" >> "$OUTPUT"
    done
else
    echo "No LXC containers to configure" >> "$OUTPUT"
fi
echo "" >> "$OUTPUT"

# VM Configurations (basic info)
echo "=== VM CONFIGURATIONS ===" >> "$OUTPUT"
VM_IDS=$(qm list 2>/dev/null | awk 'NR>2 {print $1}')
if [ -n "$VM_IDS" ]; then
    for id in $VM_IDS; do
        echo "--- VM $id ---" >> "$OUTPUT"
        echo "VM Config:" >> "$OUTPUT"
        qm config "$id" 2>&1 >> "$OUTPUT"
        echo "VM Status:" >> "$OUTPUT"
        qm status "$id" 2>&1 >> "$OUTPUT"
        echo "VM Resource Usage:" >> "$OUTPUT"
        qm monitor "$id" info balloon 2>&1 >> "$OUTPUT"
        echo "VM Hardware Info:" >> "$OUTPUT"
        qm showcmd "$id" -v 2>&1 >> "$OUTPUT"
        echo "VM Network Info:" >> "$OUTPUT"
        qm guest cmd "$id" network-get-interfaces 2>&1 >> "$OUTPUT"
        echo "VM OS Type:" >> "$OUTPUT"
        qm guest cmd "$id" get-osinfo 2>&1 >> "$OUTPUT"
        echo "" >> "$OUTPUT"
    done
else
    echo "No VMs to configure" >> "$OUTPUT"
fi
echo "" >> "$OUTPUT"

# Legacy SMB Credentials Check
echo "=== LEGACY SMB CREDENTIALS ===" >> "$OUTPUT"
if grep -R "@4qF4Po\$" /etc/pve 2>/dev/null; then
    echo "WARNING: Legacy password found in /etc/pve" >> "$OUTPUT"
else
    echo "No direct password matches in /etc/pve" >> "$OUTPUT"
fi
echo "" >> "$OUTPUT"

echo "=== COLLECTION END ===" >> "$OUTPUT"

# Output the file path for retrieval
echo "$OUTPUT"
