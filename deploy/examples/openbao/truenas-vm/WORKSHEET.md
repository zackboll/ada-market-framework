# Decisions before the installation

Copy this to a private place outside Git and fill it in there. Never write a share, token, key or
password into it. The technical values belong in a copy of [`site.conf.example`](site.conf.example).

| Decision | Proposal | Yours |
| --- | --- | --- |
| Is central storage needed at all? | Not for one collector: [systemd alone](../README.md#recommendation) | |
| Is the NAS administrator trusted with every record? | Must be yes. Otherwise use another machine | |
| TrueNAS version, checked against its status page | 25.10, latest maintenance release | |
| Pool, dataset, encryption, who unlocks it after a restart | Encrypted, no share exports it | |
| VM size and the memory that the NAS can spare | 2 vCPU, 2 GiB | |
| Fixed address, DNS name, VLAN | One private IPv4 address, internal DNS only | |
| Machines that may reach TCP 8200, and why each | Administrator, provisioning host | |
| Machines that may reach SSH | Administrator | |
| Where the CA key is kept, and who signs | Offline, not on the VM or NAS | |
| Certificate lifetime, who renews | One year; warning 30 days before | |
| Named administrators | One login each, no shared one | |
| Secret writer and provisioner | Separate identities, even for one person | |
| How long audit files are kept, and where a copy goes | 90 rotations, copy on another system | |
| Where snapshots are copied, how often, how long they are kept | Daily, another system, 90 days | |
| Who is told of a failed job, a full disk or a sealed vault, and how | An existing alert channel | |
| Longest acceptable time without unsealing | Days: only the next rotation waits | |

## Unseal shares

Five shares, three needed. No one person, building or password manager should hold three.
With fewer than three trusted people, write down here why that is acceptable: a threshold that one
person meets alone protects against theft of the disks, not against that person.

| Share | Holder | Place (not the NAS) | Handed over on | Last checked |
| --- | --- | --- | --- | --- |
| 1 | | | | |
| 2 | | | | |
| 3 | | | | |
| 4 | | | | |
| 5 | | | | |

Who replaces a holder who leaves, and by when: ____

## Sign-off before real credentials

- [ ] `prepare.py installed` finds nothing, and an address outside the lists is refused.
- [ ] Both audit destinations record a test request.
- [ ] The VM came back sealed after a restart, and three holders unsealed it.
- [ ] A snapshot from the other system was restored on an isolated machine with the original shares.
- [ ] The root token is revoked, and the named administrator can log in.
- [ ] Synthetic records only, up to here.
