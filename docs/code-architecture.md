# Code Architecture

Tidylens is an R package for classical film-frame analysis. The package turns video files into a `tl_frames` tibble, adds inspectable visual features, and detects shots and shot scales from frame rows.

## Principles

1. Film-first public API: users start from `video_*()` and `frame_extract_*()`.
2. One row per frame or representative shot frame.
3. Classical, inspectable algorithms, run locally: no cloud APIs, no opaque model services. The one exception is face detection (libfacedetection, a small pretrained CNN), used by `frame_detect_faces()` and `frame_classify_scale()`.
4. Tidy outputs: analysis functions add columns and return tibbles.
5. Optional dependencies stay optional: `av` for video extraction, `image.libfacedetection` for face detection, `ranger` for the packaged shot-scale model.

## Main Files

| File | Purpose |
|------|---------|
| `R/video.R` | Video probing, frame extraction, shot detection, shot-scale classification |
| `R/tl_frames.R` | Internal constructor and validator for `tl_frames` |
| `R/color.R` | Color feature extractors |
| `R/fluency.R` | Composition and fluency feature extractors |
| `R/texture.R` | GLCM, sharpness, contrast, and LBP texture feature extractors |
| `R/detection.R` | Face detection |
| `R/vector_representations.R` | Color-histogram vector representation |
| `R/shot_scale_features.R` | Internal engineered features for shot scale |
| `R/features.R` | `frame_extract_all()` single-pass feature extraction |
| `R/utils.R` | Shared helpers, image cache, parallel image mapping |

## Pipeline

```r
shots <- video_extract_shots("film.mp4") |>
  frame_classify_scale() |>
  frame_extract_colourfulness() |>
  frame_extract_fluency_metrics()
```

## Data Flow

1. `video_extract_*()` writes frame files and returns `tl_frames`.
2. Per-frame functions validate `tl_frames`, read `local_path` through the decoded-image cache, compute features, and bind result columns.
3. Shot-level extractors add timing columns (`start_time`, `end_time`, `duration`) and a representative frame per shot.

## Performance

Decoded frames and (for analysis resolutions up to 300px) RGB/grayscale pixel
arrays are cached in memory per session, so chained `frame_extract_*()` calls
decode each file once. Frame loops use forked workers when
`getOption("tidylens.cores")` is set or, on Unix, automatically up to 4 workers
for 8+ frames. `frame_extract_all()` is the recommended single-pass feature
extractor; `clear_tidylens_cache()` frees the caches.

## Removed In v3.x

Non-visual modules are out of scope to keep the package focused on classical visual film analysis. The internal file loader remains only as infrastructure for frame extraction.
