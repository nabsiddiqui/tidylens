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
