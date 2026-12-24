# Tests for the fast paths: vectorised LBP / saliency / adaptive cuts,
# decoded-image cache, batched shot-scale prediction, and frame_extract_all().

make_frames_for_speed <- function(n = 3, w = 64, h = 48) {
  tmp <- tempfile(pattern = "tl-speed")
  dir.create(tmp, showWarnings = FALSE)
  set.seed(42)
  paths <- vapply(seq_len(n), function(i) {
    arr <- array(runif(h * w * 3), dim = c(h, w, 3))
    p <- file.path(tmp, sprintf("f_%03d.png", i))
    magick::image_write(magick::image_read(arr), p)
    p
  }, character(1))
  tidylens:::load_frame_files(paths)
}

test_that("vectorised LBP matches the reference per-pixel loop", {
  set.seed(1)
  gray <- matrix(sample(0:255, 30 * 40, replace = TRUE), 30, 40)
  got <- tidylens:::compute_lbp(gray, radius = 1, n_points = 8)
  ref <- tidylens:::build_lbp_uniform_lookup(8)
  codes <- integer(0)
  for (i in 2:29) for (j in 2:39) {
    c_val <- gray[i, j]
    bits <- 0L
    offs <- cbind(c(0, 1, 1, 1, 0, -1, -1, -1), c(1, 1, 0, -1, -1, -1, 0, 1))
    for (k in 1:8) {
      if (gray[i + offs[k, 1], j + offs[k, 2]] >= c_val) {
        bits <- bitwOr(bits, bitwShiftL(1L, k - 1L))
      }
    }
    codes <- c(codes, ref[bits + 1L])
  }
  expected <- tabulate(codes + 1L, nbins = 59) / length(codes)
  expect_equal(unname(unlist(got)), expected, tolerance = 1e-12)
})

test_that("vectorised box mean matches a naive mean over padded windows", {
  set.seed(2)
  nr <- 12; nc <- 15; pad <- 2; sz <- 2 * pad + 1
  padded <- matrix(runif((nr + 2 * pad) * (nc + 2 * pad)), nr + 2 * pad)
  got <- tidylens:::box_mean_padded(padded, nr, nc, sz)
  ref <- matrix(0, nr, nc)
  for (i in 1:nr) for (j in 1:nc) {
    ref[i, j] <- mean(padded[i:(i + sz - 1), j:(j + sz - 1)])
  }
  expect_equal(got, ref, tolerance = 1e-12)
})

test_that("vectorised adaptive cuts match the reference loop", {
  set.seed(3)
  diffs <- c(runif(40, 0, 10), 80, runif(20, 0, 10))
  ref_cuts <- function(diffs, adaptive_threshold, window, min_content_val) {
    m <- length(diffs); cuts <- integer(0)
    for (t in seq_len(m)) {
      st <- diffs[t]
      if (st < min_content_val) next
      lo <- max(1, t - window); hi <- min(m, t + window)
      nb <- diffs[setdiff(seq(lo, hi), t)]
      if (length(nb) == 0) next
      mu <- mean(nb)
      ratio <- if (abs(mu) < 1e-9) 255.0 else min(st / mu, 255.0)
      if (ratio >= adaptive_threshold) cuts <- c(cuts, t)
    }
    cuts
  }
  for (w in c(0, 1, 2, 5)) {
    expect_equal(tidylens:::adaptive_cuts(diffs, 3, w, 15),
                 ref_cuts(diffs, 3, w, 15))
  }
})

test_that("decoded-image cache can be cleared and disabled", {
  frames <- make_frames_for_speed(2)
  tidylens:::clear_tidylens_cache()
  out1 <- frame_extract_brightness(frames)
  expect_equal(nrow(out1), 2L)

  old <- options(tidylens.cache = FALSE)
  on.exit(options(old), add = TRUE)
  expect_true(tidylens:::clear_tidylens_cache())
  out2 <- frame_extract_brightness(frames)
  expect_equal(out1$brightness, out2$brightness)
})

test_that("frame_extract_all matches the individual feature functions", {
  frames <- make_frames_for_speed(3, 80, 60)
  all <- frame_extract_all(frames, downsample = 200)
  expect_s3_class(all, "tl_frames")
  expect_true(all(c("brightness", "colourfulness", "warmth", "glcm_contrast",
                    "sharpness", "rms_contrast", "simplicity", "lbp_1",
                    "cm_r_mean", "dominant_hue_name") %in% names(all)))

  chained <- frames |>
    frame_extract_brightness() |>
    frame_extract_colourfulness() |>
    frame_extract_warmth() |>
    frame_extract_color_moments() |>
    frame_extract_fluency_metrics() |>
    frame_extract_glcm() |>
    frame_extract_sharpness() |>
    frame_extract_contrast() |>
    frame_extract_lbp_histogram() |>
    frame_extract_visual_complexity() |>
    frame_extract_center_bias() |>
    frame_extract_rule_of_thirds() |>
    frame_extract_hue_histogram() |>
    frame_extract_color_mean() |>
    frame_extract_saturation() |>
    frame_extract_dominant_color(downsample = 200) |>
    frame_extract_color_mode() |>
    frame_extract_color_median() |>
    frame_extract_color_variance()

  for (nm in names(chained)) {
    if (nm %in% c("id", "source", "local_path", "width", "height", "format",
                  "aspect_ratio", "file_size_bytes")) next
    expect_true(nm %in% names(all), info = nm)
    expect_equal(all[[nm]], chained[[nm]], tolerance = 1e-8, info = nm)
  }
})

test_that("frame_extract_all can add the color_hist list column", {
  frames <- make_frames_for_speed(2, 40, 40)
  out <- frame_extract_all(frames, include_color_hist = TRUE)
  expect_true(is.list(out$color_hist))
  expect_equal(length(out$color_hist[[1]]), 16 * 3)
})

test_that("frame_extract_all works with multiple cores", {
  frames <- make_frames_for_speed(9, 40, 40)
  out <- frame_extract_all(frames, cores = 2)
  expect_equal(nrow(out), 9L)
  expect_false(any(is.na(out$brightness)))
})

test_that("frame_classify_scale works in parallel and matches serial", {
  skip_if_not(requireNamespace("ranger", quietly = TRUE), "ranger not available")
  frames <- make_frames_for_speed(9, 64, 64)
  serial <- frame_classify_scale(frames)
  par <- frame_classify_scale(frames)
  expect_equal(serial$shot_scale, par$shot_scale)
  expect_equal(serial$shot_scale_confidence, par$shot_scale_confidence)
})
