# sg_to_IOOS.py

Prepares Seaglider NetCDF files for submission to the IOOS Glider DAC. The script puts the optical and oxygen sensors on a common time grid, renames them to IOOS-friendly names, adds CF metadata, and writes the results to a `gliderdac_proc/` subfolder. The original files are never modified.

## Requirements

- Python 3.8+
- [xarray](https://xarray.dev/)
- [NumPy](https://numpy.org/)
- [netCDF4](https://unidata.github.io/netcdf4-python/) (the backend xarray uses to read and write `.nc` files)

```bash
pip install xarray numpy netCDF4
```

## Usage

```bash
python sg_to_IOOS.py -i /path/to/netcdf_files
```

| Option | Description |
|---|---|
| `-i`, `--input_dir` | Directory containing the input `.nc` files (required in practice). |
| `--overwrite` | Reprocess every file. Without it, a file is skipped if its output in `gliderdac_proc/` is newer than the input, and reprocessed if the input has been rewritten since. |

Output files keep their original names and are written to:

```
<input_dir>/gliderdac_proc/<original_name>.nc
```

> **Tip:** After changing the script, rerun with `--overwrite`. Inputs that haven't changed are otherwise skipped, so their outputs would still come from the previous version.

## What it does

For each `*.nc` file in the input directory:

1. **Checks for a time coordinate.** Files without a `time` coordinate are skipped.
2. **Sorts and de-duplicates time.** The dataset is sorted by `time` and repeated timestamps are dropped (the first occurrence is kept).
3. **Chooses a target time grid.** If a `temperature` variable exists along `time`, its non-missing timestamps become the target grid. Otherwise the file's native `time` is used.
4. **Interpolates sensor variables** onto the target grid with linear interpolation (`numpy.interp`). Values outside the range of each sensor's valid data are set to NaN instead of extrapolated. Original attributes and encoding are kept. The file keeps its native `time` axis, so when the temperature grid is used, interpolated sensors hold values at the temperature timestamps and NaN at the others. The variables it looks for are:
   - `wlbbfl2_sig695nm_adjusted`, `wlbb2fl_sig695nm_adjusted`
   - `wlbbfl2_sig460nm_adjusted`, `wlbb2fl_sig460nm_adjusted`
   - `wlbbfl2_sig700nm_adjusted`, `wlbb2fl_sig700nm_adjusted`
   - `dissolved_oxygen`

   A variable is skipped, with a message, if it is missing, not 1-D along `time`, or has fewer than two valid points. If none can be interpolated, the file is still processed and written.
5. **Renames sensor variables.** If both instrument variants are present, the `wlbbfl2` one is used.

   | Source variable | Output name |
   |---|---|
   | `wlbbfl2_sig695nm_adjusted` / `wlbb2fl_sig695nm_adjusted` | `fluorescence` |
   | `wlbbfl2_sig460nm_adjusted` / `wlbb2fl_sig460nm_adjusted` | `cdom` |
   | `wlbbfl2_sig700nm_adjusted` / `wlbb2fl_sig700nm_adjusted` | `backscatter` |
   | `dissolved_oxygen` | `dissolved_oxygen` |

6. **Makes sure all four output variables exist.** Any of `fluorescence`, `cdom`, `backscatter` or `dissolved_oxygen` that is missing is created as an all-NaN variable along `time`, so every output file has the same structure.
7. **Adds CF attributes:**

   | Variable | `standard_name` | `units` |
   |---|---|---|
   | `fluorescence` | `mass_concentration_of_chlorophyll_a_in_sea_water` | `microgram/L` |
   | `cdom` | `concentration_of_colored_dissolved_organic_matter_in_sea_water` | `ppb/L` |
   | `backscatter` | `volume_backwards_scattering_coefficient_of_radiative_flux_in_sea_water` | `m^-1` |
   | `dissolved_oxygen` | `moles_of_oxygen_per_unit_mass_in_sea_water` | `micromoles/kg` |

   `backscatter` also gets `long_name = "Optical Backscattering Coefficient at 700nm"`. These values replace any existing `standard_name` and `units` on those variables.
8. **Sets the global `Conventions` attribute** to `CF-1.10` if the file doesn't already have one.
9. **Writes the output file** to `gliderdac_proc/`.

## Messages

The script prints a line for each decision it makes, for example:

- `Skipping up-to-date file: <name>`: the output is newer than the input (use `--overwrite` to force reprocessing).
- `Input newer than output, reprocessing: <name>`: the input was rewritten since its output was made.
- `<file>: no variables interpolated, continuing without interpolation`: none of the sensor variables could be interpolated; the file is still written.
- `<file>: missing <var>, skipping`: that sensor variable isn't in the file.
- `<var> not in dataset, filling with NaN`: a placeholder variable was created.
- `Processed: <file>`: the output was written.
- `Failed on <file>: <error>`: an error stopped that file; no new output was written for it, and the script moves on to the next file.

## Notes

- All variables in the dataset are trimmed to the de-duplicated time axis. Only the listed sensor variables are interpolated; any other variables along `time` keep their values at the native timestamps.
- `ppb/L` may be flagged by CF/IOOS compliance checkers, which validate units with UDUNITS. Use `ppb` instead unless the DAC asks for `ppb/L`.