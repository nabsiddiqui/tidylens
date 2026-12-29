# Regression tests for the 3.4.1 fixes.

solid_frames <- function(cols, size = 60) {
  tmp <- tempfile("tl-correct")
  dir.create(tmp)
  paths <- vapply(seq_along(cols), function(i) {
    p <- file.path(tmp, sprintf("f_%03d.png", i))
    magick::image_write(magick::image_blank(size, size, cols[i]), p)
    p
  }, character(1))
  tidylens:::load_frame_files(paths)
}

solid_video <- function(cols, path) {
  f <- solid_frames(cols, 64)
  utils::capture.output(suppressMessages(
    av::av_encode_video(rep(f$local_path, each = 30), path, framerate = 10,
                        verbose = FALSE)
  ))
  path
}

test_that("GLCM correlation matches the textbook definition", {
  set.seed(1)
  gray <- matrix(as.integer(pmin(255, pmax(0, cumsum(rnorm(600, 0, 20)) + 128))), 20, 30)
  q <- gray %/% 8
  a <- as.vector(q[, -30]); b <- as.vector(q[, -1])
  # Symmetric GLCM correlation is the Pearson correlation of the pooled pairs.
  expect_equal(tidylens:::compute_glcm(gray)$glcm_correlation,
               stats::cor(c(a, b), c(b, a)), tolerance = 1e-10)
})

test_that("GLCM gray levels are groups of equal width", {
  # 7 and 8 belong to neighbouring groups of 8, and 8 and 15 to the same one.
  contrast <- function(a, b, levels) {
    tidylens:::compute_glcm(matrix(c(a, b), 1), levels = levels)$glcm_contrast
  }
  expect_equal(contrast(7L, 8L, 32), 1)
  expect_equal(contrast(8L, 15L, 32), 0)
  expect_equal(contrast(247L, 248L, 32), 1)
  expect_equal(contrast(0L, 255L, 32), 31^2)
  expect_equal(contrast(0L, 1L, 256), 1)
  expect_equal(contrast(0L, 255L, 256), 255^2)
})

test_that("mode color is the middle of its bin, for any number of bins", {
  mode_of <- function(value, bins) {
    tidylens:::compute_color_mode(array(value, c(4, 4, 3)), n_bins = bins)
  }
  expect_equal(mode_of(0L, 32)$mode_r * 255, 3.5)
  expect_equal(mode_of(255L, 32)$mode_b * 255, 251.5)
  # One bin per value gives the value itself. White used to fail here.
  for (value in c(0L, 128L, 255L)) expect_equal(mode_of(value, 256)$mode_g * 255, value)
  expect_equal(mode_of(255L, 256)$mode_hex, "#FFFFFF")
})

test_that("a center region covering the whole frame gives NA outside it", {
  set.seed(3)
  m <- matrix(sample(0:255, 100, replace = TRUE), 10)
  out <- tidylens:::compute_center_bias(m, center_ratio = 1)
  expect_equal(out$center_brightness, mean(m) / 255)
  expect_true(is.na(out$center_bias))
  expect_true(is.na(out$peripheral_brightness))
})

test_that("rule of thirds looks at the same place on both sides", {
  # One bright dot, moved over the frame. The four windows must be mirror images.
  hits <- function(nr, nc) {
    score <- matrix(0, nr, nc)
    for (i in seq_len(nr)) for (j in seq_len(nc)) {
      px <- new.env()
      px$nr <- nr
      px$nc <- nc
      px$grad <- matrix(0, nr, nc)
      px$grad[i, j] <- 1
      score[i, j] <- tidylens:::compute_rule_of_thirds(px)$rule_of_thirds
    }
    score > 0
  }
  for (size in list(c(30, 45), c(31, 44), c(32, 46))) {
    h <- hits(size[1], size[2])
    expect_equal(sum(h), 100)
    expect_equal(h, h[rev(seq_len(size[1])), ])
    expect_equal(h, h[, rev(seq_len(size[2]))])
  }
})

test_that("dominant color is the most common color, not the average", {
  rgb <- array(0L, dim = c(10, 10, 3))
  rgb[, 1:7, 1] <- 200L               # 70% red
  rgb[, 8:10, 3] <- 250L              # 30% blue
  out <- tidylens:::compute_dominant_color(rgb)
  expect_equal(out$dominant_color_hex, "#C80000")
  expect_equal(out$dominant_color_r, 200L)
  expect_equal(out$dominant_color_proportion, 0.7)
})

test_that("center region is centered", {
  m <- matrix(0L, 8, 8)
  m[3:6, 3:6] <- 255L
  out <- tidylens:::compute_center_bias(m)
  expect_equal(out$center_brightness, 1)
  expect_equal(out$peripheral_brightness, 0)
})

test_that("hues on a bin edge land in the upper bin", {
  # Every one of these colors has a hue of exactly 30 degrees.
  d <- 1:60 * 2L
  rgb <- array(c(100L + d, 100L + d %/% 2L, rep(100L, 60)), dim = c(6, 10, 3))
  out <- tidylens:::compute_hue_histogram(rgb)
  expect_equal(out$dominant_hue_name, "orange")
  expect_equal(out$dominant_hue_proportion, 1)
})

test_that("black-and-white frames work in every feature", {
  frames <- solid_frames(c("#000000", "#808080", "#ffffff"))
  out <- frame_extract_all(frames)
  expect_equal(nrow(out), 3L)
  expect_true(all(is.na(out$dominant_hue)))
  expect_equal(out$dominant_hue_name, rep("gray", 3))
  # No colored pixels, so there is no spread of hues to measure.
  expect_true(all(is.na(out$hue_entropy)))
  expect_true(all(is.na(out$hue_concentration)))
})

test_that("an unreadable frame gives NA in its own row", {
  for (cores in c(1, 2)) {
    old <- options(tidylens.cores = cores)
    for (bad in c(2, 5)) {
      frames <- solid_frames(c("#000000", "#404040", "#808080", "#c0c0c0", "#ffffff"))
      expected <- c(0, 64, 128, 192, 255) / 255
      expected[bad] <- NA
      writeLines("junk", frames$local_path[bad])
      out <- suppressWarnings(frame_extract_brightness(frames))
      expect_equal(out$brightness, expected, tolerance = 1e-6)
    }
    options(old)
  }
})

test_that("content method has a usable default threshold", {
  frames <- solid_frames(c(rep("#202020", 3), rep("#282828", 3), rep("#f0f0f0", 3)))
  shots <- suppressMessages(detect_shot_changes(frames, method = "content"))
  expect_equal(shots$start_frame, c(1L, 7L))
})

test_that("a content score equal to the threshold is a cut", {
  find <- function(method) {
    quiet_shots <- suppressMessages(tidylens:::find_shots(
      c(1, 27, 1), letters[1:4], method, 27, 3, 2, 15, 0
    ))
    quiet_shots$start_frame
  }
  expect_equal(find("content"), c(1L, 3L))
})

test_that("frames from different videos never overwrite each other", {
  skip_if_not_installed("av")
  v1 <- solid_video(c("#ff0000", "#00ff00"), tempfile(fileext = ".mp4"))
  v2 <- solid_video(c("#0000ff", "#ffffff"), tempfile(fileext = ".mp4"))
  quiet <- function(e) {
    utils::capture.output(r <- suppressMessages(e), type = "output")
    r
  }
  channel <- function(x) {
    x <- frame_extract_color_mean(x)
    round(cbind(x$mean_r, x$mean_g, x$mean_b))
  }
  expected <- rbind(c(1, 0, 0), c(0, 1, 0), c(0, 0, 1), c(1, 1, 1))

  both <- quiet(video_extract_shots(c(v1, v2)))
  expect_equal(channel(both), expected)
  expect_equal(sum(grepl("^video_source", names(both))), 1L)
  expect_equal(basename(both$video_source), basename(rep(c(v1, v2), each = 2)))

  first <- quiet(video_extract_shots(v1))
  second <- quiet(video_extract_shots(v2))
  expect_equal(rbind(channel(first), channel(second)), expected)
})
