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
  q <- floor(gray / 256 * (32 - 0.001))
  a <- as.vector(q[, -30]); b <- as.vector(q[, -1])
  # Symmetric GLCM correlation is the Pearson correlation of the pooled pairs.
  expect_equal(tidylens:::compute_glcm(gray)$glcm_correlation,
               stats::cor(c(a, b), c(b, a)), tolerance = 1e-10)
})

test_that("spectral residual saliency follows Hou & Zhang (2007)", {
  set.seed(3)
  nr <- 40; nc <- 64
  g <- matrix(runif(nr * nc, 0, 0.1), nr, nc)
  g[8:13, 45:52] <- 1
  got <- tidylens:::spectral_residual_saliency(g)

  # Independent version: explicit 2-D DFT matrices and looped 3x3 average.
  dft <- function(n, sign) exp(sign * 2i * pi * outer(0:(n - 1), 0:(n - 1)) / n)
  f <- dft(nr, -1) %*% g %*% dft(nc, -1)
  l <- log(Mod(f) + 1e-8)
  avg <- l
  for (i in 1:nr) for (j in 1:nc) {
    avg[i, j] <- mean(l[pmin(pmax((i - 1):(i + 1), 1), nr),
                        pmin(pmax((j - 1):(j + 1), 1), nc)])
  }
  s <- Mod(dft(nr, 1) %*% exp(l - avg + 1i * Arg(f)) %*% dft(nc, 1))^2
  blur <- s
  for (i in 1:nr) for (j in 1:nc) {
    w <- outer(dnorm(1:nr, i, 2.5), dnorm(1:nc, j, 2.5))
    blur[i, j] <- sum(w * s) / sum(w)
  }
  expected <- (blur - min(blur)) / diff(range(blur))
  expect_equal(got$map, expected, tolerance = 1e-6)

  # The bright patch is the salient thing, in the upper right.
  top <- which(got$map == max(got$map), arr.ind = TRUE)
  expect_true(top[1] %in% 5:16 && top[2] %in% 42:55)
})

test_that("flat frames have no saliency", {
  out <- tidylens:::spectral_residual_saliency(matrix(0.5, 36, 64))
  expect_equal(out$coverage, 0)
  expect_equal(out$centroid_x, 0.5)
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
