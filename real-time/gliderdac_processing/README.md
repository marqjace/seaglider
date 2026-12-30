# Seaglider → IOOS Glider DAC real-time pipeline

This folder holds the scripts that send Seaglider sg686's real-time data to the [IOOS Glider DAC](https://gliders.ioos.us/). Every 15 minutes a cron job runs `sync.bash`. When new processed data is ready, it runs `sg_to_IOOS.py` to make DAC-ready NetCDF files and uploads the new ones to the DAC's FTP server. You get an email only when something goes wrong.

```
seaglider.pub processing                cron (every 15 min)
───────────────────                     ───────────────────
writes  real-time/gliderdac/*.nc   sync.bash
touches real-time/.completed  ──►    ├─ anything new since .last_sync?  no → exit
                                     ├─ sg_to_IOOS.py  → gliderdac/gliderdac_proc/*.nc
                                     ├─ upload new files via FTPS → gliders.ioos.us
                                     └─ all OK → update .last_sync
                                   errors → stderr → email (MAILTO)
```

## Contents

- [Files and folders](#files-and-folders)
- [Requirements](#requirements)
- [Setup](#setup)
- [sg_to_IOOS.py](#sg_to_ioospy)
- [sync.bash](#syncbash)
- [Cron job and email alerts](#cron-job-and-email-alerts)
- [Logs](#logs)
- [Common tasks](#common-tasks)
- [Troubleshooting](#troubleshooting)
- [Notes and caveats](#notes-and-caveats)

## Files and folders

```
seaglider-raw/
├── software/
│   ├── scripts/
│   │   ├── sg_to_IOOS.py        # converts files for the DAC
│   │   └── sync.bash            # processes and uploads; run by cron
│   └── logs/
│       ├── sync.log             # what sync.bash and sg_to_IOOS.py did
│       └── cron_sync.log        # anything else sync.bash prints to stdout
└── 20260918_sg686/
    └── real-time/
        ├── .completed           # touched by upstream processing when a batch is done
        └── gliderdac/
            ├── *.nc             # input files from upstream processing
            ├── .last_sync       # timestamp of the last fully successful upload
            └── gliderdac_proc/
                └── *.nc         # DAC-ready output files (these are uploaded)
```

Full paths used by the scripts:

| What | Path |
|---|---|
| Base directory | `/home/server/pi/homes/marqjace/grg/seaglider-raw` |
| Scripts | `…/seaglider-raw/software/scripts/` |
| Logs | `…/seaglider-raw/software/logs/` |
| Python interpreter (pixi) | `/home/server/hpc/grg/pixi_env/.pixi/envs/default/bin/python` |
| DAC upload URL | `ftp://gliders.ioos.us/glider-YYYYMMDDTHHMM/` |

## Requirements

- **Python 3.8+** with `xarray`, `numpy` and `netCDF4`, provided by the pixi environment above. To set up a separate environment instead:
  ```bash
  pip install xarray numpy netCDF4
  ```
- **bash**, **curl**, **flock** and GNU coreutils (`stat`, `touch`, `date`). All are standard on Linux.
- **A Glider DAC account** with a dataset registered for the deployment (`sg686-20260918T0700`).
- **Outbound mail from the server** (`sendmail`/`postfix`), so cron can send alerts.

## Setup

### 1. DAC credentials

`curl --netrc` reads the DAC login from `~/.netrc` of the user that runs the cron job:

```
machine gliders.ioos.us
login YOUR_DAC_USERNAME
password YOUR_DAC_PASSWORD
```

Make it readable only by you:

```bash
chmod 600 ~/.netrc
```

### 2. Make the scripts executable

```bash
chmod +x /home/server/pi/homes/marqjace/grg/seaglider-raw/software/scripts/sync.bash
chmod +x /home/server/pi/homes/marqjace/grg/seaglider-raw/software/scripts/sg_to_IOOS.py
```

### 3. Test by hand

Run sync.bash once and check the log:

```bash
bash /home/server/pi/homes/marqjace/grg/seaglider-raw/software/scripts/sync.bash
tail -n 50 /home/server/pi/homes/marqjace/grg/seaglider-raw/software/logs/sync.log
```

If nothing happens, either `.completed` doesn't exist yet or there's nothing new since `.last_sync`. See [Common tasks](#common-tasks) to force a run.

### 4. Install the cron job

See [Cron job and email alerts](#cron-job-and-email-alerts).

## sg_to_IOOS.py

Converts Seaglider NetCDF files into DAC-ready files: puts the optical and oxygen sensors on a common time grid, gives them IOOS variable names, and adds CF metadata. Original files are never modified.

### Usage

```bash
python sg_to_IOOS.py -i /path/to/gliderdac
```

| Option | Description |
|---|---|
| `-i`, `--input_dir` | Directory containing the input `.nc` files. |
| `--overwrite` | Reprocess every file. Without it, a file is skipped if its output is newer than the input, and reprocessed if the input has been rewritten since. |

Outputs keep the input file name and are written to `<input_dir>/gliderdac_proc/`.

### Processing steps

For each `*.nc` file in the input directory:

1. **Checks for a time coordinate.** Files without `time` are skipped.
2. **Sorts and de-duplicates time.** Repeated timestamps are dropped; the first is kept.
3. **Chooses the target time grid.** If a `temperature` variable exists along `time`, its non-missing timestamps are the target. Otherwise the native `time` is used.
4. **Interpolates the sensor variables** linearly (`numpy.interp`) onto the target timestamps. Values outside each sensor's valid data range are left as NaN, not extrapolated. Attributes and encoding are kept. The file keeps its native `time` axis, so with the temperature grid, sensors hold values at temperature timestamps and NaN elsewhere. The variables it looks for are:
   - `wlbbfl2_sig695nm_adjusted`, `wlbb2fl_sig695nm_adjusted`
   - `wlbbfl2_sig460nm_adjusted`, `wlbb2fl_sig460nm_adjusted`
   - `wlbbfl2_sig700nm_adjusted`, `wlbb2fl_sig700nm_adjusted`
   - `dissolved_oxygen`

   A variable is skipped, with a message, if it's missing, not 1-D along `time`, or has fewer than two valid points. If none can be interpolated, the file is still written.
5. **Renames the sensors.** If both instrument variants exist, `wlbbfl2` is used.

   | Source variable | Output name |
   |---|---|
   | `wlbbfl2_sig695nm_adjusted` / `wlbb2fl_sig695nm_adjusted` | `fluorescence` |
   | `wlbbfl2_sig460nm_adjusted` / `wlbb2fl_sig460nm_adjusted` | `cdom` |
   | `wlbbfl2_sig700nm_adjusted` / `wlbb2fl_sig700nm_adjusted` | `backscatter` |
   | `dissolved_oxygen` | `dissolved_oxygen` |

6. **Fills in missing variables.** Any of the four output variables that doesn't exist is created as all-NaN along `time`, so every output has the same structure.
7. **Adds CF attributes**, replacing any existing `standard_name` and `units`:

   | Variable | `standard_name` | `units` |
   |---|---|---|
   | `fluorescence` | `mass_concentration_of_chlorophyll_a_in_sea_water` | `microgram/L` |
   | `cdom` | `concentration_of_colored_dissolved_organic_matter_in_sea_water` | `ppb/L` |
   | `backscatter` | `volume_backwards_scattering_coefficient_of_radiative_flux_in_sea_water` | `m^-1` |
   | `dissolved_oxygen` | `moles_of_oxygen_per_unit_mass_in_sea_water` | `micromoles/kg` |

   `backscatter` also gets `long_name = "Optical Backscattering Coefficient at 700nm"`.
8. **Sets the global `Conventions`** attribute to `CF-1.10` if the file doesn't have one.
9. **Writes the output** to `gliderdac_proc/`.

### Messages

| Message | Meaning |
|---|---|
| `Skipping up-to-date file: <name>` | The output is newer than the input. |
| `Input newer than output, reprocessing: <name>` | The input was rewritten since its output was made. |
| `<file>: missing <var>, skipping` | That sensor variable isn't in the file. |
| `<file>: no variables interpolated, continuing without interpolation` | No sensor could be interpolated; the file is still written. |
| `<file>: <var> not in dataset, filling with NaN` | A placeholder variable was created. |
| `Processed: <file>` | The output was written. |
| `Failed on <file>: <error>` | An error stopped that file. No new output was written, and it will be retried on the next run. |

## sync.bash

Decides whether there's anything new, runs `sg_to_IOOS.py`, uploads new outputs to the DAC, and keeps track of what has been sent.

### Configuration

Set at the top of the script:

| Variable | Purpose |
|---|---|
| `PYTHON` | Python interpreter used to run `sg_to_IOOS.py`. |
| `SCRIPT` | Path to `sg_to_IOOS.py`. |
| `BASE_DIR` | Base data directory. |
| `FTP_URL` | DAC upload folder for this deployment. Must end in `/`. |
| `LOG_FILE` | Where the script writes what it does. |

The deployment folder is set in the `for` line: `"$BASE_DIR"/20260918_sg686/real-time/gliderdac`. It has no wildcard, so the loop runs once. Replacing it with a pattern such as `"$BASE_DIR"/*_sg*/real-time/gliderdac` would process several deployments, but they would all upload to the one `FTP_URL`. See [Common tasks](#start-a-new-deployment).

### How it decides what to do

The script uses two timestamp files:

- **`real-time/.completed`** is touched by upstream processing whenever a new batch of `gliderdac/*.nc` files is ready. These scripts never create it.
- **`gliderdac/.last_sync`** is managed by sync.bash. Its modification time records the newest file covered by the last fully successful sync.

On each run:

1. If `.completed` doesn't exist, it exits.
2. If `.completed` is not newer than `.last_sync`, there's nothing new, and it exits quietly. If `.last_sync` doesn't exist, it counts as time zero, so everything is new.
3. It writes `Sync <UTC timestamp>` to `sync.log` and runs `sg_to_IOOS.py -i <gliderdac>`. That only reprocesses inputs newer than their outputs.
4. It uploads every `gliderdac_proc/*.nc` file newer than `.last_sync` (as read at the start of the run) with:
   ```
   curl --netrc --ssl-reqd --ftp-create-dirs --fail --silent --show-error \
        --retry 3 --retry-delay 5 -T <file> <FTP_URL>
   ```
   - `--netrc`: the login comes from `~/.netrc`.
   - `--ssl-reqd`: the connection must be encrypted (FTPS).
   - `--retry 3 --retry-delay 5`: retries temporary network errors.
   - `--fail`: a refused upload counts as a failure.
5. **If every upload succeeded,** it sets `.last_sync` to the newest of `.completed` and the uploaded files, and logs `Sync complete`.
   **If any upload failed,** it leaves `.last_sync` unchanged and logs how many failed. The next run retries every file from this run, which harmlessly re-sends the ones that succeeded.

### Error handling

- `set -euo pipefail` stops the script on any unexpected error.
- An `ERR` trap prints `sync.bash failed (exit N) at line L: <command>` to stderr when that happens.
- A failed upload prints `Upload failed: <file>` to stderr and to `sync.log`.

Anything on stderr is emailed by cron (see below). Output from `sg_to_IOOS.py` and `curl` goes to `sync.log`.

## Cron job and email alerts

### The crontab

Edit with `crontab -e` as the user who owns `~/.netrc`:

```
MAILTO="you@example.edu"

*/15 * * * * /usr/bin/flock -n /tmp/sync_sg686.lock /bin/bash /home/server/pi/homes/marqjace/grg/seaglider-raw/software/scripts/sync.bash >> /home/server/pi/homes/marqjace/grg/seaglider-raw/software/logs/cron_sync.log
```

| Part | What it does |
|---|---|
| `MAILTO="…"` | Where cron emails output. Separate several addresses with commas. Applies to every job below it. |
| `*/15 * * * *` | Runs every 15 minutes. Set this to roughly how often new data arrives. |
| `/usr/bin/flock -n /tmp/sync_sg686.lock` | Skips a run, silently, if the previous one is still going (for example a slow upload). |
| `/bin/bash …/sync.bash` | Runs the script. |
| `>> …/cron_sync.log` | Sends stdout to a log file. **stderr is not redirected**, so cron emails it. |

Check it's installed with `crontab -l`.

### What gets emailed

Cron emails only what a job prints to stderr, so you get mail for:

- **Failed uploads:** `Upload failed: <file>`, plus curl's error.
- **Script errors:** `sync.bash failed (exit N) at line L: …`, for example if Python crashes outright or a path is missing.

You do **not** get mail for normal runs, runs with nothing new, runs skipped by `flock`, or per-file problems inside `sg_to_IOOS.py` (those are in `sync.log`).

Don't run the script with `bash -x` from cron. Its trace goes to stderr, so you'd get an email every 15 minutes. To keep a trace, add this near the top of sync.bash instead:

```bash
exec 3>> /home/server/pi/homes/marqjace/grg/seaglider-raw/software/logs/cron_sync.log
BASH_XTRACEFD=3
set -x
```

### Testing mail

Add a temporary line that always prints to stderr:

```
* * * * * echo "cron mail test" >&2
```

An email should arrive within a minute. **Remove the line afterwards.** If nothing arrives, check that the server can send mail (`echo test | mail -s test you@example.edu`) or ask your system administrator.

## Logs

| File | Contents |
|---|---|
| `software/logs/sync.log` | One block per sync: `Sync <timestamp>`, sg_to_IOOS.py messages, `Uploading …`, curl errors, `Upload failed: …`, and `Sync complete` or the failure count. |
| `software/logs/cron_sync.log` | Any stdout from sync.bash not already sent to `sync.log` (normally empty), plus the trace if you turned it on. |

Neither log is rotated. Over a long deployment, trim them now and then or set up `logrotate`.

A typical successful run in `sync.log`:

```
Sync 20261230224004
Skipping up-to-date file: sg686_20260918T0700_0001.nc
Input newer than output, reprocessing: sg686_20260918T0700_0002.nc
Processed: …/gliderdac/sg686_20260918T0700_0002.nc
Uploading …/gliderdac/gliderdac_proc/sg686_20260918T0700_0002.nc
Sync complete
```

## Common tasks

### Run a sync now

```bash
bash /home/server/pi/homes/marqjace/grg/seaglider-raw/software/scripts/sync.bash
```

It does nothing unless `.completed` is newer than `.last_sync`. To force a run, touch `.completed`:

```bash
touch /home/server/pi/homes/marqjace/grg/seaglider-raw/20260918_sg686/real-time/.completed
```

### Re-upload everything

Delete `.last_sync`. The next run uploads every file in `gliderdac_proc/`:

```bash
rm /home/server/pi/homes/marqjace/grg/seaglider-raw/20260918_sg686/real-time/gliderdac/.last_sync
```

### Reprocess everything (after changing sg_to_IOOS.py)

Rebuild all outputs, then let the next sync upload them. They are newer than `.last_sync`, so they go automatically once `.completed` is touched:

```bash
/home/server/hpc/grg/pixi_env/.pixi/envs/default/bin/python \
  /home/server/pi/homes/marqjace/grg/seaglider-raw/software/scripts/sg_to_IOOS.py \
  -i /home/server/pi/homes/marqjace/grg/seaglider-raw/20260918_sg686/real-time/gliderdac \
  --overwrite
touch /home/server/pi/homes/marqjace/grg/seaglider-raw/20260918_sg686/real-time/.completed
```

### Pause uploads

Comment out the cron line with `#` in `crontab -e`, and remove the `#` to resume. Nothing is lost: the next run picks up everything since `.last_sync`.

### Start a new deployment

1. Register the new dataset on the Glider DAC.
2. In sync.bash, change `FTP_URL` to the new DAC folder (for example `ftp://gliders.ioos.us/sg686-YYYYMMDDTHHMM/`) and change the deployment folder in the `for` line.
3. Change the lock file name in the crontab if you want separate locks for separate deployments.
4. Run sync.bash by hand once and check `sync.log`.

## Troubleshooting

| Symptom | Likely cause and fix |
|---|---|
| Nothing in `sync.log` | `.completed` is missing or not newer than `.last_sync`. Check the timestamps with `ls -l --time-style=full-iso` on both files. |
| `Sync` lines but no `Uploading` | No output is newer than `.last_sync`. Possibly sg_to_IOOS.py skipped every file (check its messages), or the inputs haven't changed. |
| `Upload failed` emails | Check curl's error in `sync.log`. `(67)` usually means a bad login (check `~/.netrc`); `(6)`/`(7)`/`(28)` are network or DNS problems; `(55)` means the transfer was cut off. It retries on the next run. |
| `Failed on <file>` in `sync.log` | sg_to_IOOS.py couldn't process that file; the error follows. It's retried each run until fixed. |
| No email when something fails | Check `MAILTO` in `crontab -l`, make sure stderr isn't redirected in the cron line, and run the mail test above. |
| Email every 15 minutes | Something keeps writing to stderr: `bash -x` in the cron line, or an upload that fails every time. |
| Same file uploaded repeatedly | An upload in the same run is failing, so `.last_sync` isn't moving forward. Fix the failing upload. |

## Notes and caveats

- **`ppb/L` units:** CF/IOOS compliance checkers validate units with UDUNITS and may flag `ppb/L`. Use `ppb` unless the DAC asks for `ppb/L`.
- **Existing attributes are replaced:** sg_to_IOOS.py replaces `standard_name` and `units` on variables that already have them. Make sure the source data really is in the units listed.
- **Native time axis:** outputs keep every native timestamp, not just the temperature ones. Add `ds = ds.sel(time=target_time)` before the interpolation loop if you want files on the temperature grid only.
- **Re-uploads overwrite:** uploading a file with the same name replaces it on the DAC, so retries and reprocessing are safe.