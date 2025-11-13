# Proxmox Infrastructure Inventory

Generated: 2025-11-13 12:00:00

---

## Executive Summary

**Total Nodes**: 4
**Nodes with CIFS Issues**: 0

---

## Node: Node1 (192.168.1.100)

| Attribute | Value |
|-----------|-------|
| FQDN | node1.local |
| PVE Version | 8.4.14 |
| Cluster | Standalone |
| Uptime | 2 days, 4 hours, 12 minutes |
| IP Addresses | 192.168.1.100 |

### Storage

- local (dir): active
- local-lvm (lvmthin): active

### LXC Containers (2)

| ID | Name | Status | Hostname | IP | Cores | Memory |
|----|------|--------|----------|----|----|--------|
| 101 | ExampleLXC1 | running | ExampleLXC1 | 192.168.1.110 | 2 | 2048 MB |
| 102 | ExampleLXC2 | running | ExampleLXC2 | 192.168.1.111 | 1 | 1024 MB |

### Virtual Machines (1)

| ID | Name | Status | CPU | RAM | Disk | Network | OS Type |
|----|------|--------|-----|-----|------|---------|---------|
| 201 | ExampleVM1 | running | 2 | 4096 MB | local-lvm:vm-201-disk-0,size=32G | vmbr0 | linux |

---
## Node: Node2 (192.168.1.101)

| Attribute | Value |
|-----------|-------|
| FQDN | node2.local |
| PVE Version | 8.4.14 |
| Cluster | Standalone |
| Uptime | 1 day, 6 hours, 30 minutes |
| IP Addresses | 192.168.1.101 |

### Storage

- local (dir): active
- local-lvm (lvmthin): active

### LXC Containers (1)

| ID | Name | Status | Hostname | IP | Cores | Memory |
|----|------|--------|----------|----|----|--------|
| 103 | ExampleLXC3 | running | ExampleLXC3 | 192.168.1.112 | 1 | 1024 MB |

### Virtual Machines (1)

| ID | Name | Status | CPU | RAM | Disk | Network | OS Type |
|----|------|--------|-----|-----|------|---------|---------|
| 202 | ExampleVM2 | running | 4 | 8192 MB | local-lvm:vm-202-disk-0,size=64G | vmbr0 | windows |

---
## Node: Node3 (192.168.1.102)

| Attribute | Value |
|-----------|-------|
| FQDN | node3.local |
| PVE Version | 8.4.14 |
| Cluster | Standalone |
| Uptime | 3 days, 2 hours, 5 minutes |
| IP Addresses | 192.168.1.102 |

### Storage

- local (dir): active
- local-lvm (lvmthin): active

### LXC Containers (0)

No LXCs found

### Virtual Machines (2)

| ID | Name | Status | CPU | RAM | Disk | Network | OS Type |
|----|------|--------|-----|-----|------|---------|---------|
| 203 | ExampleVM3 | running | 2 | 2048 MB | local-lvm:vm-203-disk-0,size=16G | vmbr0 | linux |
| 204 | ExampleVM4 | stopped | 2 | 2048 MB | local-lvm:vm-204-disk-0,size=16G | vmbr0 | linux |

---
## Node: Node4 (192.168.1.103)

| Attribute | Value |
|-----------|-------|
| FQDN | node4.local |
| PVE Version | 8.4.14 |
| Cluster | Standalone |
| Uptime | 5 days, 1 hour, 20 minutes |
| IP Addresses | 192.168.1.103 |

### Storage

- local (dir): active
- local-lvm (lvmthin): active

### LXC Containers (1)

| ID | Name | Status | Hostname | IP | Cores | Memory |
|----|------|--------|----------|----|----|--------|
| 104 | ExampleLXC4 | running | ExampleLXC4 | 192.168.1.113 | 2 | 2048 MB |

### Virtual Machines (0)

No VMs found

---
