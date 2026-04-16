# ArchiveManager: Industrial Storage Lifecycle Pipeline


<p align="center">
  <img src="https://img.shields.io/badge/PowerShell-5.1+-blue?style=for-the-badge&logo=powershell" alt="PowerShell">
  <img src="https://img.shields.io/badge/Robocopy-High_Performance-orange?style=for-the-badge&logo=windows" alt="Robocopy">
  <img src="https://img.shields.io/badge/JSON-Config-lightgrey?style=for-the-badge&logo=json" alt="JSON Config">
  <img src="https://img.shields.io/badge/Security-SHA256_Verified-green?style=for-the-badge&logo=shield-lock" alt="SHA256">
  <img src="https://img.shields.io/badge/Status-Industrial_Grade-blue?style=for-the-badge" alt="Status">
</p>


## 📖 Introduction
The ArchiveManager is an enterprise-grade framework designed to automate the movement of aged files from source paths to destination archives. Built with a focus on Zero Data Loss, it replaces risky "move" commands with a robust four-stage pipeline: Configure → Copy → Verify → Delete


## 🚀 Key Features for Teams
- Safety-First Archiving: Uses Robocopy for high-performance transfers but avoids the /MOV switch to prevent data loss during network interruptions.
- Post-Copy Verification: Employs PowerShell logic to confirm file existence, length, and timestamps at the destination before any source data is touched.
- Deep Integrity: Optional SHA256 hash matching for high-compliance environments.
- Bottom-Up Pruning: Automatically identifies and removes empty directory branches post-purge to maintain storage health.
- Idempotent Execution: Designed to be run repeatedly; files that fail verification remain in the source and are retried in the next run.

## 🛠 Project Structure
To maintain a professional environment, the repository is organized as follows:
`````
ArchiveManager/
├── src/                    # Primary Logic
│   └── ArchiveMove_Main.ps1
├── config/                 # Environment Settings
│   └── config.json         # JSON Configuration
├── Logs/                   # Runtime Artifacts
│   ├── Report/             # CSV & Path TXT reports
│   └── Running/            # Transcript & Session logs
└── ReadMe.md               # Documentation
`````

## ⚙️ Configuration
The system is driven by a config.json file. Each entry represents an independent "environment" processed sequentially

## Example config.json
`````
{
  "Finance_Production": {
    "sourcePath": "C:\\Data\\Finance",
    "destinationPath": "D:\\Archive\\Finance",
    "excludedDirs": ["C:\\Data\\Finance\\Temp"],
    "reportPath": "D:\\ArchiveManager\\Logs\\Finance\\Reports",
    "DaysOld": 30,
    "VerifyWithChecksum": true,
    "MaxThreads": 8
  }
}
`````

## 🧪 Testing & Learning
For developers and administrators, Test Mode is the primary learning tool:
- Enabled by default in ArchiveMove_Main.ps1 for safety.
- Displays the full Robocopy command without executing it.
- Simulates verification and deletion decisions in the console and logs.

## 📊 Operational Runbook
1. Deployment: The system is currently installed on the abcd-archive server on the E: drive.
2. Scheduling: Trigger the script via Task Scheduler daily (off-hours) or weekly.
3. Auditing: Review the timestamped .txt and .csv reports in the reportPath to confirm deletion counts and verify successful archives.

## 🛡 Safety Controls
- Service Account: Ensure the execution account has Read/Write/Delete permissions on both source and destination.
- No Direct Deletes: The script never deletes a file unless it has been fully copied and verified at the destination.
- Exclusion Validation: Always validate excludedDirs in -TestMode before moving to a production run.