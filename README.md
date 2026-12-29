<p align="center">
  <img src="man/figures/logo.png" alt="Tidylens Logo" width="350">
  <br>
  <em>Classical, tidy film-frame analysis in R</em>
</p>

<p align="center">
<a href="https://github.com/nabsiddiqui/tidylens"><img src="https://img.shields.io/badge/R--CMD--check-passing-brightgreen" alt="R-CMD-check"></a>
<a href="https://opensource.org/licenses/MIT"><img src="https://img.shields.io/badge/License-MIT-yellow.svg" alt="License: MIT"></a>
</p>

---

## Installation

```r
devtools::install_github("nabsiddiqui/tidylens")
```

For video extraction, install the `av` package:

```r
install.packages("av")
```

Then run this once. It downloads the free [ffmpeg](https://ffmpeg.org) program, which reads video 6 to 15 times faster and saves sharper frames:

```r
tidylens::install_ffmpeg()
```

It works on macOS, Windows, and Linux and needs no administrator rights. If you already have ffmpeg, tidylens finds it by itself.

---

## What tidylens Does

Tidylens is a local-first toolkit for film analysis in R. It turns a video file into a `tl_frames` tibble, then lets you add classical, inspectable visual features and detect shots.

Every feature is a plain formula that runs on your own computer: no CNNs, no trained models, and no cloud APIs.

```r
library(tidylens)

frames <- video_extract_frames_by_seconds("movie.mp4", every = 5)
#> tl_frames tibble: one row per extracted frame
```

---

## Video To Frames

```r
# Get video info
video_get_info("movie.mp4")

# Extract one frame every 5 seconds
frames <- video_extract_frames_by_seconds("movie.mp4", every = 5)

# Sample 100 evenly spaced frames
frames <- video_extract_frames_evenly("movie.mp4", n = 100)

# Pull encoder I-frames; fast, no shot detection
keyframes <- video_extract_keyframes("movie.mp4")
```

`video_extract_frames_by_seconds()`, `video_extract_frames_evenly()`, and `video_extract_keyframes()` produce frame rows. These are useful for color, composition, texture, and vector-representation features.

---

## Shot Analysis

```r
shots <- video_extract_shots("movie.mp4")
# columns include: shot_id, start_time, end_time, duration
```

Every frame is analyzed, so each cut is placed on its exact frame. It looks for abrupt cuts; a fade or dissolve between two shots usually does not count as one. For a quicker, rougher pass that misses many cuts, sample fewer frames:

```r
shots <- video_extract_shots("movie.mp4", fps = 2)
```

`video_extract_shots()` detects shot boundaries and returns one representative frame per shot. Shot rows carry `duration`, `start_time`, and `end_time` for downstream pacing analysis you do yourself.

---

## Per-Frame Features

The fastest path is `frame_extract_all()`, which computes every scalar feature
in one pass with a single decode per image:

```r
frames <- frames |> frame_extract_all()
```

Or add features a la carte, in any combination:

```r
frames <- frames |>
  frame_extract_brightness() |>
  frame_extract_colourfulness() |>
  frame_extract_warmth() |>
  frame_extract_dominant_color() |>
  frame_extract_fluency_metrics() |>
  frame_extract_glcm() |>
  frame_extract_sharpness() |>
  frame_extract_color_histogram()
```

Decoded frames are cached in memory across calls, so chained
`frame_extract_*()` functions read each file once. On macOS and Linux, frames
are processed in parallel on up to 8 cores.

| Option | Effect |
|--------|--------|
| `options(tidylens.cores = 4)` | Number of cores to use |
| `options(tidylens.cache_mb = 1024)` | Cache size in MB (default 512) |
| `options(tidylens.cache = FALSE)` | Turn the cache off; `clear_tidylens_cache()` empties it |
| `options(tidylens.ffmpeg = FALSE)` | Read video with `av` even if ffmpeg is installed |

Selected feature families:

| Family | Examples |
|--------|----------|
| Color | `frame_extract_brightness()`, `frame_extract_warmth()`, `frame_extract_hue_histogram()` |
| Composition | `frame_extract_fluency_metrics()`, `frame_extract_rule_of_thirds()`, `frame_extract_center_bias()` |
| Texture | `frame_extract_glcm()`, `frame_extract_sharpness()`, `frame_extract_contrast()` |
| Vector representations | `frame_extract_color_histogram()`, `frame_extract_lbp_histogram()` |

---

## Complete Pipeline

```r
library(tidylens)

shots <- video_extract_shots("movie.mp4") |>
  frame_extract_all()
```

---

## Function Reference

### Video

`video_download()`, `video_get_info()`, `video_extract_frames_by_seconds()`, `video_extract_frames_evenly()`, `video_extract_shots()`, `video_extract_keyframes()`

### Frame Features

`frame_extract_all()`, `frame_extract_brightness()`, `frame_extract_color_mean()`, `frame_extract_color_median()`, `frame_extract_color_mode()`, `frame_extract_saturation()`, `frame_extract_colourfulness()`, `frame_extract_warmth()`, `frame_extract_dominant_color()`, `frame_extract_color_variance()`, `frame_extract_color_moments()`, `frame_extract_hue_histogram()`, `frame_extract_fluency_metrics()`, `frame_extract_rule_of_thirds()`, `frame_extract_visual_complexity()`, `frame_extract_center_bias()`, `frame_extract_glcm()`, `frame_extract_sharpness()`, `frame_extract_contrast()`, `frame_extract_color_histogram()`, `frame_extract_lbp_histogram()`

### Utilities

`is_tl_frames()`, `clear_tidylens_cache()`, `install_ffmpeg()`

---

## License

MIT (c) Nabeel Siddiqui

## Citation

```text
Siddiqui, N. (2026). tidylens: Classical Film-Frame Analysis in R.
R package. https://github.com/nabsiddiqui/tidylens
```
