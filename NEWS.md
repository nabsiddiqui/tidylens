# tidylens 4.2.0

Every feature was recalculated independently in Python, and frame and shot times
were checked on videos whose cuts and frame numbers are known.

## Changed

* `video_extract_shots()` analyzes every frame by default (`fps = NULL`) instead
  of 2 per second. In a fast-cut trailer that finds 9 cuts instead of 3, each on
  its exact frame. `start_frame`, `end_frame`, and `n_frames` therefore count
  the film's own frames. Use `fps = 2` for the old behaviour.
* Without ffmpeg, frame and shot times are now the same as with it. `av` used to
  ignore time stamps, which put times off by many seconds in films with an uneven
  frame rate or a picture that starts after the sound. Shot detection also no
  longer saves every analyzed frame as an image, but it needs temporary disk
  space: up to about 2 GB for each hour of film.
* Without ffmpeg, a damaged film gives the frames before the damage and a
  warning instead of an error.

## Fixed (output values change)

* `frame_extract_glcm()` grouped gray values unevenly: with 32 levels the darkest
  group held 9 values and the brightest 7, instead of 8 each. On film frames the
  typical change is under 1%, but nearly black frames can change a lot.
* `frame_extract_rule_of_thirds()` looked up to one pixel too far up and left.
* `frame_extract_color_mode()` returned a color half a level too bright, and
  failed on white frames with `n_bins = 256`.
* `frame_extract_hue_histogram()` gives `NA` for `hue_entropy` and
  `hue_concentration` when a frame has no color. It used to report 0 and 1, as if
  a black-and-white frame had a single strong hue.
* `aspect_ratio` is the shape shown on screen. It was wrong for DVDs and other
  video with non-square pixels.
* `method = "content"` counts a score equal to the threshold as a cut, as
  documented.

## Fixed (wrong or missing frames)

* `video_extract_frames_by_seconds()` with frames 5 or more seconds apart could
  leave out the end of a film with an uneven frame rate.
* `video_extract_frames_evenly()` returned fewer than `n` frames when the sound
  was longer than the picture.
* `video_extract_shots(position = "first")` failed when the picture started later
  than the sound.
* `frame_extract_center_bias(center_ratio = 1)` no longer fails.

## Documentation

* Extracted frames come from the middle of each interval: with `every = 5`, from
  about 2.5, 7.5, ... seconds.
* Formulas are given for the fluency, rule of thirds, and complexity scores, and
  the differences from PySceneDetect and imagefluency are stated.
* Shot detection finds abrupt cuts. The help now says that fades and dissolves
  are usually missed.

# tidylens 4.1.0

## Faster

Times are for a 12-minute 720p film on an Apple M4, 4.0.0 against 4.1.0 with
ffmpeg installed.

| Task | 4.0.0 | 4.1.0 |
|------|-------|-------|
| `video_extract_shots()` | 40.6 s | 5.8 s |
| `video_extract_frames_evenly(n = 100)` | 25.9 s | 1.5 s |
| `video_extract_frames_by_seconds(fps = 2)` | 31.0 s | 4.7 s |
| `video_extract_keyframes()` | 29.5 s | 2.9 s |
| `frame_extract_all()`, 1,468 frames | 12.9 s | 3.7 s |
| 19 chained `frame_extract_*()` calls, 1,468 frames | 174 s | 6.2 s |

* Video is read with the `ffmpeg` program when it is installed. Without it, the
  `av` package is used as before. `options(tidylens.ffmpeg = FALSE)` forces `av`;
  a path selects a particular ffmpeg.
* `video_extract_shots()` no longer saves every analyzed frame, only one image
  per shot.
* Frames are decoded in parallel, on up to 8 cores (was 4).
* The cache now holds a whole film. It used to keep 256 frames, so longer films
  were decoded again on every call. `options(tidylens.cache_mb = 512)` sets its
  size and replaces `tidylens.cache_size`.

## New

* `install_ffmpeg()` downloads ffmpeg for macOS, Windows, or Linux, without
  administrator rights.
* `video_extract_shots(fps = NULL)` analyzes every frame. On the film above it
  finds all 129 cuts that PySceneDetect's adaptive detector finds, plus 5 more,
  in 10 seconds. The default `fps = 2` finds 83 of the 129.

## Fixed (values change for newly extracted frames)

Feature values for image files you already have are unchanged.

* HD video no longer gets a color shift. JPEG frames from BT.709 video, the HD
  standard, were about 3 levels (of 255) too green on an ordinary frame and up
  to 13 levels off in strong reds.
* With ffmpeg, frames are saved as high-quality JPEGs. `av` compresses them
  heavily, which put sharpness off by about 7% and GLCM contrast by 4%; both are
  now within 0.5% of lossless frames. Files are about four times larger.
* Shot scores are calculated from the video itself instead of from compressed
  JPEGs, so a few cuts can move.

## Fixed (errors)

* `detect_shot_changes()` no longer fails when a frame cannot be read.
* `video_extract_keyframes()` no longer deletes other images in `output_dir`
  whose names start with the same prefix.
* The console is no longer flooded with "Adding frame" messages.
* `purrr` is no longer needed.

# tidylens 4.0.0

## Removed (breaking)

* `frame_detect_faces()` and `frame_classify_scale()`. Both relied on
  libfacedetection, a pretrained CNN, and shot scale was only about 64%
  accurate. Every remaining feature is a plain formula. To keep using the
  removed functions, install the last version that had them:
  `devtools::install_github("nabsiddiqui/tidylens@86ca05d")`.
* The packaged Random Forest model, its training scripts, and the suggested
  packages `ranger` and `image.libfacedetection`.

Shot detection (`video_extract_shots()`, `detect_shot_changes()`) is unchanged.

# tidylens 3.4.1

## Fixed (output values change)

* `frame_extract_dominant_color()` now returns the most common color group and
  its share of pixels. It used to return the average color of the whole frame,
  which is what `frame_extract_color_mean()` is for. Its default `downsample` is
  now 200, matching `frame_extract_all()`.
* `frame_classify_scale()` now uses the spectral residual saliency method as
  published by Hou & Zhang (2007), checked against an independent version. The
  Random Forest was retrained on 74 CineScale films to match. Held-out accuracy
  is unchanged at about 64%, but individual labels can differ.
* `glcm_correlation` used per-row vectors instead of the scalar mean gray level,
  which inflated it. It now matches scikit-image.
* `frame_extract_center_bias()` centers its region exactly; it was one pixel too
  large on the top and left.
* `frame_extract_hue_histogram()` no longer misplaces hues that fall exactly on
  a bin edge.
* `detect_shot_changes()` and `video_extract_shots()` with `method = "content"`
  default to a threshold of 27. The old default of 0.5 made nearly every frame
  its own shot. The `"histogram"` default is still 0.5.

## Fixed (errors and data mix-ups)

* `video_extract_shots()` with several videos no longer overwrites the first
  video's frames with the last one's. Extraction functions now default to a new
  temporary directory per call, so separate calls cannot collide either.
* `video_extract_shots()` returns one `video_source` column instead of two
  renamed copies.
* Black-and-white films no longer crash `frame_extract_hue_histogram()` and
  `frame_extract_all()`.
* An unreadable frame gives `NA` in its own row instead of an error.
* `frame_detect_faces()` holds one full-size frame per worker in memory instead
  of all of them.
* `frame_classify_scale()` breaks exact ties the same way every time.
* `frame_classify_scale()` warns when `image.libfacedetection` is missing, since
  every frame is then treated as having no faces.
* Documentation no longer says the package uses no CNNs: face detection, and so
  shot scale, relies on libfacedetection, a small pretrained CNN run locally.

# tidylens 3.4.0

## New

* `frame_extract_all()` computes every scalar per-frame feature (color, tone,
  composition, fluency, texture, GLCM, sharpness, contrast, LBP) in a single
  pass over each image, with column names and values matching the individual
  `frame_extract_*()` functions. Optional `include_color_hist = TRUE` adds the
  `color_hist` list column.
* Decoded-image and pixel-array caching: chained feature calls no longer
  re-read or re-decode the same frames. Caches are bounded (options
  `tidylens.cache` and `tidylens.cache_size`) and keyed by path, mtime, size,
  and downsample. `clear_tidylens_cache()` frees them.
* Multi-core execution for frame loops. Uses `getOption("tidylens.cores")`, or
  up to 4 forked workers automatically for 8+ frames on Unix.
* `frame_classify_scale()` now batches ranger predictions into one call and
  caches the packaged model in memory.

## Faster

* LBP histogram is vectorised (matrix comparisons instead of a per-pixel R
  loop) — roughly 20x faster on the compute itself.
* Spectral-residual saliency box filter is now a separable vectorised mean
  instead of a per-pixel double loop; adaptive shot-cut selection is O(n) via
  prefix sums instead of a growing `c()` loop.
* GLCM index tables and the uniform-LBP lookup are computed once per session.
* `frame_extract_dominant_color()` uses the closed-form channel mean (a
  one-cluster k-means solution) instead of running `kmeans(nstart = 3)`.
* Image mapping avoids redundant reads and resizes; `video_extract_shots()`
  and `detect_shot_changes()` reuse the same cached decode path.

## Fixed

* `frame_extract_sharpness()` now computes the documented variance of the
  4-neighbour Laplacian rather than the gradient-magnitude variance.
* `frame_extract_rule_of_thirds()` samples a 5x5 window around each power
  point as documented (previously 11x11).
* `frame_extract_color_moments()` requests explicit RGB channels.
* `frame_detect_faces()` uses the actual image dimensions for face-area
  proportions instead of possibly-missing tibble columns.
* `frame_extract_fluency_metrics()` and `frame_extract_visual_complexity()`
  round luminance bins instead of truncating them.
* `test-frame-extraction.R` no longer fails to load when optional `av` is
  missing.
