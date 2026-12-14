# VBR Backup Inventory

An inventory of every backup and restore point on a Veeam Backup & Replication (VBR) server, read offline to size a Veeam Data Cloud Vault and to plan moving or copying backups between repositories.

## Language

### Backups and their files

**Backup**:
The set of files VBR keeps for one job on one repository, or for one part of such a set. A backup is either a parent backup or a child backup.
_Avoid_: Backup set, chain (for the whole backup)

**Parent backup**:
A backup with no parent above it. Totals taken over parent backups count each file once.
_Avoid_: Top-level backup, main backup

**Child backup**:
A backup under a parent backup: one per source job in a backup copy, one per agent in an agent job, or one per machine in a per-machine chain. Its restore points belong to it, not to its parent.
_Avoid_: Sub-backup, worker backup

**Restore point**:
One recoverable state of one workload at one point in time.
_Avoid_: Backup (for a single point), snapshot

**Storage file**:
One file on a repository that holds backup data. A file can hold restore points of several workloads, so sizes are counted per file, not per point.
_Avoid_: Storage, backup file (when a single point is meant)

**Refused backup**:
A backup whose restore points VBR won't list, so only its storage files can be read. Application plug-in backups and plug-in backup copies are refused.
_Avoid_: Unreadable backup, failed backup

**Locked backup**:
An imported encrypted backup that hasn't been unlocked with its password yet. VBR lists it apart from other backups.
_Avoid_: Encrypted backup (for this case)

**Chain format**:
How a backup's files are laid out: per-machine with separate metadata files, per-machine with a single metadata file, single-file, or a mix of these. It decides whether a backup can be moved to object storage. A backup detached by a format upgrade keeps its old format.
_Avoid_: Backup format, per-VM setting

### Job links

**Job link**:
How a backup relates to the job it was created under: linked, imported, orphaned or detached.
_Avoid_: Job state, ownership

**Linked backup**:
A backup whose job still exists and still owns it.

**Imported backup**:
A backup brought into VBR from its files. Background retention never touches it.

**Linked by policy tag**:
A public cloud backup (Azure IaaS) that VBR flags as imported and that carries no job Id, matched to its job because exactly one job of the same job type carries the backup's policy tag. Its job's retention applies, as for a linked backup.

**Linked by name**:
A public cloud backup (Azure IaaS) that VBR flags as imported and that carries no job Id, matched to its job because no job carries its policy tag and exactly one job has the same name and job type. Its job's retention applies, as for a linked backup.

**Orphaned backup**:
A backup whose job has been deleted. VBR still applies background retention to it, but the settings it uses can't be read, so its retention is unknown to the inventory.
_Avoid_: Detached backup (when the job is gone)

**Detached backup**:
A backup split off from its job while that job still exists, for example by a chain format upgrade. Its former job's current settings stand in for its retention.
_Avoid_: Orphaned backup (when the job still exists)

**Former job**:
The job a detached backup was detached from. Its current settings may have changed since the backup was detached.
_Avoid_: Last known job, original job

### Retention

**Retention source**:
Where a backup's retention came from: its job, its former job, an application policy matched by name, the plug-in side, none (imported), or unknown. A child backup takes its parent's retention and retention source.
_Avoid_: Retention origin

**Background retention**:
The retention VBR applies to backups no job processes any more. It applies to orphaned backups, not to imported ones.

### Encryption

**Encryption roll-up**:
Whether none, some or all of a backup's storage files are encrypted by the job. A parent backup's roll-up covers its children's files too; a child's covers only its own.
_Avoid_: Encryption state

**Standalone encryption**:
The repository setting that encrypts the backups standalone agents and plug-ins store there, which have no job setting of their own.
_Avoid_: Repository encryption

### Plug-ins

**Hypervisor plug-in**:
A plug-in that protects virtual machines on a platform other than VMware or Hyper-V, such as AHV, Proxmox or Morpheus. Its restore points can be read through its child backups.

**Application plug-in**:
A plug-in that protects a database, such as SQL Server, SAP HANA or Oracle RMAN. Its restore points can't be read; only its storage files can.

**Application policy**:
A VBR-managed policy for an application plug-in. It holds the retention, in days, and the GFS settings.
_Avoid_: Plug-in policy, application job

**Per-host plug-in job**:
The job an application policy creates for each protected host. Its backups point to it, not to the policy; the policy is found only by the job's name.

**Standalone plug-in job**:
A plug-in job configured on the plug-in side, with no application policy. VBR holds no retention for it.
_Avoid_: Unmanaged policy

**Plug-in backup copy**:
A copy of plug-in backups to another repository. Like an application plug-in backup, it's a refused backup, child included.

### Jobs

**Legacy periodic copy job**:
A backup copy job created on VBR v11a or earlier. Its backups can't be moved.
_Avoid_: Backup sync job

**Agent job mode**:
Whether VBR or the agent itself manages an agent job. Agent-managed policies can't be copied or moved to another job.

### Repositories and tiers

**Vault**:
One Veeam Data Cloud Vault. VBR reports a Vault under one type when it serves as a repository or performance extent and under another when it serves as a capacity extent; either way it is a Vault.
_Avoid_: VDC

**Performance tier**:
The extents of a scale-out repository that backups land on first.

**Capacity tier**:
The object storage of a scale-out repository that backups are copied or moved to from the performance tier.

**Archive tier**:
The object storage of a scale-out repository that older GFS backups are archived to.

**Effective tier policy**:
A tier's copy or move policy, counted only when the tier itself is on.
_Avoid_: Tier setting

### Backup server

**Platform**:
Whether the backup server runs on Windows or on the Veeam Software Appliance. Some Move rules apply only to Windows backup servers.
_Avoid_: Backup server OS, Linux server
