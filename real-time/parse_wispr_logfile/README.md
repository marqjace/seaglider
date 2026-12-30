# parse_wispr_logfile.py

Parses Seaglider log files for WISPR (passive acoustic recorder) storage card messages and plots used and free space on each card across dives.

## What it does

1. Finds every `*.log` file in a directory.
2. Reads the dive number and all `$WS_CARDS` and `$SDF` lines from each file.
3. Sorts the dives by dive number.
4. Saves a two-panel stacked area plot (`wispr_card_space.png`) of used and free storage on card 1 and card 2.

## Requirements

- Python 3.9 or later
- matplotlib
- numpy (imported, but not currently used)

```
pip install matplotlib numpy
```

## Usage

1. Edit the settings at the bottom of the script:

   ```python
   LOG_DIR   = rf"C:\Users\marqjace\data\seaglider\sg266\2026_11_02_wispr"
   SAVE_PATH = os.path.join(LOG_DIR, "wispr_card_space.png")
   ```

2. Run it:

   ```
   python parse_wispr_logfile.py
   ```

The script prints the dives it parsed and writes the plot to `SAVE_PATH`, overwriting any existing file of that name. It does not open a plot window.

## Input format

The dive number comes from the first line that starts with `dive:`, for example `dive: 12`. If there is none, the dive number is set to `-1`.

Data lines are comma-separated, with an optional checksum after a `*` in the last field. All other lines are ignored.

### `$SDF`: storage per card (used for the plot)

| Position | Field | Type |
|---|---|---|
| 0 | `type` (`$SDF`) | str |
| 1 | `number_of_cards` | str |
| 2 | `card1_state` | int |
| 3 | `card1_total_storage` | int |
| 4 | `card1_free_storage` | int |
| 5 | `card2_state` | int |
| 6 | `card2_total_storage` | int |
| 7 | `card2_free_storage` | int |

### `$WS_CARDS`: recorder settings and status (parsed, not plotted)

| Position | Field | Type |
|---|---|---|
| 0 | `type` (`$WS_CARDS`) | str |
| 1 | `subtype` | str |
| 2 | `epoch` | int |
| 3 | `state` | int |
| 4 | `mode` | int |
| 5 | `sampling_rate` | int |
| 6 | `sample_size` | int |
| 7 | `gain` | float |
| 8 | `file_size` | float |
| 9 | `total` | int |
| 10 | `free` | int |

In both cases the checksum is stored in `crc`, or as an empty string if absent.

## Functions

| Function | Purpose |
|---|---|
| `parse_all_logfiles(log_dir, pattern="*.log")` | Parses all matching files and returns a list of `DiveDataset`, sorted by dive number |
| `parse_logfile(filepath)` | Parses one file into a `DiveDataset` |
| `plot_card_space(dives, save_path)` | Plots card storage and saves the figure at 300 dpi |

Each `DiveDataset` has a `dive_number`, a list of `ws_cards` records and a list of `sdf` records. For example, added to the end of the script:

```python
for dive in dives:
    for rec in dive.ws_cards:
        print(dive.dive_number, rec.epoch, rec.sampling_rate, rec.gain, rec.free)
```

To support another message type, add a dataclass, a parser function and an entry in `PARSERS`, then add a list to `DiveDataset` and append to it in `parse_logfile`.

## Notes and limitations

- **One point per dive:** only the last `$SDF` record in each file is plotted. Dives without one are left out, and the plot connects straight across the gap.
- **Units:** `$SDF` storage values are assumed to be bytes and are divided by 1024³, so the "GB" on the axes is strictly GiB.
- **Checksums** are stored but not verified.
- **Malformed lines** are skipped with a printed message.
- **At least two dives are needed** for a visible plot, because a stacked area has no width with only one.
- **`save_path` is required in practice:** it defaults to `None`, but `plot_card_space` fails without a path.
- **Importing the script runs it:** the usage code is not under `if __name__ == "__main__":`, so importing its functions elsewhere also parses `LOG_DIR` and attempts the plot.

## Troubleshooting

| Message | Likely cause |
|---|---|
| `No files found matching ...` | `LOG_DIR` is wrong, or the files don't end in `.log` |
| `No SDF data to plot.` | No valid `$SDF` lines were found in any file |
| `Skipping malformed line in dive ...` | A line has missing or non-numeric fields |