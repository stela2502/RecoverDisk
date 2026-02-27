# RecoverDisk

**RecoverDisk** is a PowerShell-based data recovery and disk migration tool designed for **unstable, slow, or failing drives**.

It focuses on **robust, resumable copying** of all accessible data from one physical disk to another, while avoiding common pitfalls such as system junk, sleeping drives, and aggressive parallel I/O.

---

## ⚠️ Disclaimer

This tool does **not guarantee full recovery**.

If a disk is physically failing:

* stop if clicking increases
* consider imaging tools (e.g. ddrescue)

---

## 🚀 Features

* Copy all drive-letter volumes from one disk to another
* Handles **flaky / spinning-down HDDs**
* Uses **robocopy in recovery mode**
* Skips unnecessary system files (pagefile, hibernation, update leftovers)
* Automatic destination setup (initialize + format if needed)
* Detailed logging (per run)
* Supports **dry-run (`-WhatIf`)**
* Safe defaults for unstable hardware

---

## ⚠️ Use Case

This tool is designed for:

* Recovering data from **failing disks**
* Migrating data to a **new replacement drive**
* Situations where:

  * Explorer works inconsistently
  * robocopy fails with default settings
  * disks spin down or disconnect intermittently

---

## 📦 Installation

Clone the repository:

```powershell
git clone https://github.com/stela2502/RecoverDisk.git
cd RecoverDisk
```

Import the module:

```powershell
Import-Module .\RecoverDisk.psm1 -Force
```

---

## 🧪 Usage

### Show available disks and mappings

```powershell
Recover-Disk
```

This prints:

* Physical disks
* Drive letters
* Volume sizes

---

### Run recovery

```powershell
Recover-Disk -From 1 -To 0
```

### Dry run

```powershell
Recover-Disk -From 1 -To 0 -WhatIf
```

---

## 🧠 How it works

For each source volume:

1. Detects drive letters on source disk
2. Ensures destination disk is writable
3. Creates destination folders:

   ```
   I:\D_copy
   I:\E_copy
   ```
4. Warms up the disk (prevents spin-up failures)
5. Runs robocopy with recovery-safe settings

---

## 🔧 Robocopy strategy

Key parameters:

* `/MT:1` → avoids stressing failing disks
* `/Z` or `/ZB` → restartable mode
* `/R:1 /W:2` → minimal retry stall
* `/FFT` → timestamp tolerance
* `/XJ` → avoids junction loops

---

## 🧹 Automatic exclusions (Rescue Preset)

### Files

* `pagefile.sys`
* `hiberfil.sys`
* `swapfile.sys`

### Directories

* `$Recycle.Bin`
* `System Volume Information`
* `$WINDOWS.~TMP`
* `$WINDOWS.~BT`
* `Windows.old`
* `Windows\Temp`
* `Windows\SoftwareDistribution\Download`

These are:

* safe to skip
* large
* frequently corrupted
* useless for recovery

---

## 📄 Output

### Structure

```
I:\
├── D_copy\
├── E_copy\
├── F_copy\
└── Recover-Disk-logs\
```

### Logs

* robocopy logs per run
* summary file with:

  * total data copied
  * exit codes
  * failures

---

## 📊 Exit Codes

Robocopy exit codes:

| Code | Meaning      |
| ---- | ------------ |
| 0–3  | Success      |
| 4–7  | Minor issues |
| ≥8   | Failures     |

RecoverDisk reports failures but continues copying other volumes.

---

## 🧠 Recommendations

* Use **Threads = 1** for unstable disks
* Avoid high parallelism (`/MT > 1`)
* Monitor:

  * unusual clicking
  * long stalls
  * repeated retries

---

## 🔥 Tips

### Copy critical data first

If disk is degrading:

```powershell
robocopy D:\Users I:\D_copy\Users ...
```

---

### Resume safely

Re-running the command will:

* skip already copied files
* continue where it stopped

---

### Identify largest files after recovery

```powershell
Get-ChildItem I:\ -Recurse | Sort Length -Descending | Select -First 20
```


---

## 🛠 Roadmap

* [ ] Retry failed files pass
* [ ] Size-based skip rules
* [ ] Progress aggregation
* [ ] Smart prioritization (user data first)

---

## 👤 Author

Stefan Lang
Bioinformatics / HPC / Rust tooling

---

## 📜 License

MIT License

