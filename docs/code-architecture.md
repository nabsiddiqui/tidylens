# Code Architecture

Tidylens is an R package for classical film-frame analysis. The package turns video files into a `tl_frames` tibble, adds inspectable visual features, and detects shots from frame rows.

## Principles

1. Film-first public API: users start from `video_*()` and `frame_extract_*()`.
2. One row per frame or representative shot frame.
3. Classical, inspectable algorithms only, run locally: no CNNs, no trained models, no cloud APIs.
4. Tidy outputs: analysis functions add columns and return tibbles.
5. Optional dependencies stay optional: `av` for video extraction, the `ffmpeg` program for speed and frame quality.
6. The same image file always gives the same numbers. Speed work must not change feature values.

## Main Files

| File | Purpose |
|------|---------|
| `R/video.R` | Video probing, frame extraction, shot detection |
| `R/ffmpeg.R` | Reading video: full pass, jumping to frames, I-frames, pixel stream, color conversion, `av` fallback |
| `R/tl_frames.R` | Internal constructor and validator for `tl_frames` |
| `R/color.R` | Color feature extractors |
| `R/fluency.R` | Composition and fluency feature extractors |
| `R/texture.R` | GLCM, sharpness, contrast, and LBP texture feature extractors |
| `R/vector_representations.R` | Color-histogram vector representation |
| `R/features.R` | `frame_extract_all()` single-pass feature extraction |
| `R/utils.R` | Pixel cache, shared pixel views (`as_px()`), parallel image mapping |

## Pipeline

```r
shots <- video_extract_shots("film.mp4") |>
  frame_extract_colourfulness() |>
  frame_extract_fluency_metrics()
```

## Data Flow

1. `video_extract_*()` writes frame files and returns `tl_frames`.
2. Per-frame functions validate `tl_frames`, read `local_path` through the pixel cache, compute features, and bind result columns.
3. Shot-level extractors add timing columns (`start_time`, `end_time`, `duration`) and a representative frame per shot.

## Performance

- **Video.** `write_frames()` decodes everything once. For frames at least 5
  seconds apart, and for the one image per shot, `grab_frames()` jumps to each
  frame instead; it picks exactly the frame a full pass would, and the files are
  identical. Shot detection streams 100px frames through a pipe
  (`stream_rgb()`) and never writes them to disk.
- **Frames.** Worker processes decode and compute (`map_images()`), up to 8 on
  Unix for 8+ frames. Decoded frames are cached as raw bytes, 512 MB by default,
  so chained calls decode each file once.
- **Features.** `as_px()` gives each frame lazy views (channels, histograms,
  gradient) that are computed once and shared. Means, medians, and deviations
  come from 256-bin histograms, which are exact for 8-bit pixels.
- **What is left** is mostly decoding: H.264 for video, ImageMagick's resize for
  frames.

## Removed In v3.x

Non-visual modules are out of scope to keep the package focused on classical visual film analysis. The internal file loader remains only as infrastructure for frame extraction.
