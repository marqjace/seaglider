# oxy_gain_correction_linear.py

Applies a time-varying gain correction to Seaglider dissolved oxygen data (Aanderaa 4831 optode).

The gain changes linearly from a start value to an end value over the mission, to account for sensor drift. Each dive file gets one gain, interpolated from the first timestamp in the file.

## Requirements

- Python 3
- `numpy`
- `xarray`
- `netCDF4`

```bash
pip install numpy xarray netCDF4
```

## Usage

```bash
python oxy_gain_correction_linear.py MISSION --start_gain START --end_gain END
```

| Argument | Description |
|---|---|
| `MISSION` | Mission folder name, e.g. `20260314_sg266` |
| `--start_gain` | Gain at the first dive file (required) |
| `--end_gain` | Gain at the last dive file (required) |

Example (gain values are for illustration only):

```bash
python oxy_gain_correction_linear.py 20260314_sg266 --start_gain 1.05 --end_gain 1.08
```

For a constant gain, use the same value for both.

## Files

All paths are under `/home/server/pi/homes/marqjace/grg/`, which is set in the script. Edit the script to use a different location.

| | Path |
|---|---|
| Input | `seaglider-raw/MISSION/real-time/*.nc` |
| Output | `seaglider-proc/MISSION/real-time/*.nc` |
| Log | `seaglider-proc/MISSION/real-time/logs/oxy_gain_correction_YYYYMMDD_HHMMSS.log` |

Output folders are created if needed. Output files keep the input filenames.

## Output

Each output file contains the original data plus a new variable:

```
aanderaa4831_dissolved_oxygen_adjusted = aanderaa4831_dissolved_oxygen * gain
```

The gain used is stored in the new variable's `gain` attribute. The original oxygen variable is not changed.

## Notes

- **Existing output is overwritten.** `oxy_gain_correction.py` writes to the same folder and filenames, so the last script run wins.
- **Nothing is printed to the terminal.** Check the log for progress and errors.
- Files without `aanderaa4831_dissolved_oxygen` are saved without the adjusted variable.
- Files that fail during correction are logged and skipped.
- `compass_timeouts_times_truck` is left out of the output files.
- Every input file needs a readable `time` variable. One bad file can stop the whole run.