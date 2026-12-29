# Reading video through ffmpeg and av, and the kernels behind shot detection.

quiet <- function(e) {
  utils::capture.output(r <- suppressMessages(e), type = "output")
  r
}

has_ffmpeg <- function() nzchar(Sys.which("ffmpeg"))

# A noisy video with a hard cut every `seconds_per_shot` seconds.
cut_video <- function(n_shots = 4, seconds_per_shot = 6, fps = 5,
                      path = tempfile(fileext = ".mp4")) {
  dir <- tempfile("tl-cuts")
  dir.create(dir)
  set.seed(7)
  frames <- unlist(lapply(seq_len(n_shots), function(shot) {
    base <- array(rep(runif(3), each = 48 * 64), dim = c(48, 64, 3))
    vapply(seq_len(seconds_per_shot * fps), function(k) {
      noisy <- base * 0.8 + array(runif(48 * 64 * 3, 0, 0.15), dim = dim(base))
      p <- file.path(dir, sprintf("s%02d_%03d.png", shot, k))
      magick::image_write(magick::image_read(noisy), p)
      p
    }, character(1))
  }))
  quiet(av::av_encode_video(frames, path, framerate = fps, verbose = FALSE))
  path
}

checksum <- function(x) unname(tools::md5sum(x$local_path))

test_that("jumping to frames gives the same files as decoding everything", {
  skip_if_not_installed("av")
  skip_if_not(has_ffmpeg())
  v <- cut_video()
  sparse <- quiet(video_extract_frames_by_seconds(v, every = 5))
  full <- tidylens:::write_frames(v, tempfile(), "f", "jpg", 1 / 5)
  expect_gt(nrow(sparse), 3)
  expect_equal(checksum(sparse), unname(tools::md5sum(full)))
})

test_that("shots are found on every frame and return the right images", {
  skip_if_not_installed("av")
  skip_if_not(has_ffmpeg())
  v <- cut_video()
  shots <- quiet(video_extract_shots(v, fps = NULL))
  expect_equal(shots$start_time, c(0, 6, 12, 18))
  expect_equal(shots$n_frames, rep(30L, 4))
  # Only the representative frames are written.
  expect_length(list.files(dirname(shots$local_path[1])), 4)
  all_frames <- quiet(video_extract_frames_by_seconds(v, fps = 5))
  expect_equal(checksum(shots), checksum(all_frames)[c(15, 45, 75, 105)])
})

test_that("everything works without the ffmpeg program", {
  skip_if_not_installed("av")
  v <- cut_video()
  old <- options(tidylens.ffmpeg = FALSE)
  on.exit(options(old))
  shots <- quiet(video_extract_shots(v))
  expect_equal(shots$start_time, c(0, 6, 12, 18))
  expect_equal(nrow(quiet(video_extract_frames_evenly(v, 3))), 3L)
  expect_gt(nrow(quiet(video_extract_keyframes(v))), 0)
})

test_that("HD video keeps its colors", {
  skip_if_not_installed("av")
  skip_if_not(has_ffmpeg())
  v <- tempfile(fileext = ".mkv")
  # BT.709, the HD standard, for a plain red-orange picture.
  system2(Sys.which("ffmpeg"), c(
    "-nostdin -v error -y -f lavfi -i color=0xC83C28:s=64x64:r=5:d=2",
    "-vf scale=out_color_matrix=bt709:out_range=tv,format=yuv420p",
    "-c:v ffv1 -colorspace bt709 -color_primaries bt709 -color_trc bt709 -color_range tv",
    shQuote(v)
  ))
  skip_if_not(file.exists(v))
  for (use_ffmpeg in c(TRUE, FALSE)) {
    old <- options(tidylens.ffmpeg = use_ffmpeg)
    out <- frame_extract_color_mean(quiet(video_extract_frames_by_seconds(v, every = 1)))
    options(old)
    mean_rgb <- c(out$mean_r[1], out$mean_g[1], out$mean_b[1]) * 255
    # What a lossless decode gives. Without conversion it is 187, 46, 39.
    expect_lt(max(abs(mean_rgb - c(198, 59, 36))), 3)
  }
})

test_that("extraction leaves other files in the folder alone", {
  skip_if_not_installed("av")
  v <- cut_video(n_shots = 2, seconds_per_shot = 2)
  dir <- tempfile("tl keep's 100")
  dir.create(dir)
  mine <- file.path(dir, c("keyframe_notes.jpg", "frame_999999.jpg"))
  file.create(mine)
  frames <- quiet(video_extract_frames_by_seconds(v, every = 1, output_dir = dir))
  quiet(video_extract_keyframes(v, output_dir = dir))
  expect_equal(nrow(frames), 4L)
  expect_true(all(file.exists(mine)))
})

test_that("each system gets the right ffmpeg build", {
  build <- function(...) basename(tidylens:::ffmpeg_build(...)$url)
  expect_equal(build("Darwin", "arm64"), "ffmpeg-darwin-arm64.gz")
  expect_equal(build("Darwin", "x86_64"), "ffmpeg-darwin-x64.gz")
  expect_equal(build("Linux", "aarch64"), "ffmpeg-linux-arm64.gz")
  expect_equal(build("Windows", "x86-64"), "ffmpeg-win32-x64.gz")
  expect_error(build("SunOS", "sun4v"), "No ready-made ffmpeg")
})

test_that("a program is only installed when its fingerprint matches", {
  packed <- tempfile(fileext = ".gz")
  con <- gzfile(packed, "wb")
  writeBin(charToRaw("program"), con)
  close(con)
  url <- paste0("file://", normalizePath(packed, winslash = "/"))
  dest <- file.path(tempfile("tl-install"), "program")

  expect_error(tidylens:::fetch_program(url, "wrong", dest), "damaged")
  expect_length(list.files(dirname(dest)), 0)

  tidylens:::fetch_program(url, cli::hash_sha256("program"), dest)
  expect_equal(readLines(dest, warn = FALSE), "program")
  expect_equal(list.files(dirname(dest)), "program")
})

test_that("shot scores match a direct calculation", {
  set.seed(2)
  frame <- function() matrix(sample(0:255, 3 * 50, replace = TRUE), 3)
  a <- frame()
  b <- frame()
  hsv <- function(x) grDevices::rgb2hsv(x) * c(256, 255, 255)
  d <- abs(hsv(a) - hsv(b))
  d[1, ] <- pmin(d[1, ], 256 - d[1, ])
  expect_equal(tidylens:::score_block(c(a, b), 2, "content", 16), mean(d))

  h <- function(x) c(apply(x, 1, function(ch) tabulate(ch %/% 16 + 1, 16))) / 150
  p <- h(a)
  q <- h(b)
  expect_equal(tidylens:::score_block(c(a, b), 2, "histogram", 16),
               sum(((p - q)^2 / (p + q))[p + q > 0]) / 2)
})

test_that("shot detection survives unreadable and differently sized frames", {
  dir <- tempfile("tl-odd")
  dir.create(dir)
  size <- c(40, 40, 40, 40, 60, 60)
  paths <- file.path(dir, sprintf("f%d.png", 1:6))
  for (i in 1:6) magick::image_write(magick::image_blank(size[i], 40, "#404040"), paths[i])
  frames <- tidylens:::load_frame_files(paths)
  writeLines("junk", paths[2])
  for (method in c("adaptive", "content", "histogram")) {
    shots <- suppressWarnings(quiet(detect_shot_changes(frames, method = method)))
    expect_equal(shots$start_frame, c(1L, 5L), info = method)
  }
})

test_that("histogram statistics equal the ordinary ones", {
  set.seed(4)
  for (n in c(2, 9, 500)) {
    x <- sample(c(0:3, 200:255), n, replace = TRUE)
    h <- tabulate(x + 1L, 256L)
    expect_equal(tidylens:::hist_mean(h), mean(x))
    expect_equal(tidylens:::hist_sd(h), stats::sd(x))
    expect_equal(tidylens:::hist_median(h), stats::median(x))
    expect_equal(tidylens:::hist_range(h), range(x))
  }
})

test_that("the pixel cache stays within its limit and keeps the current film", {
  old <- options(tidylens.cache_mb = 1000 / 1024^2)
  on.exit({
    options(old)
    clear_tidylens_cache()
  })
  clear_tidylens_cache()
  held <- function() sort(ls(tidylens:::.tl_cache$pixels))
  tidylens:::tl_cache_store(c("a", "b"), list(raw(400), raw(400)))
  tidylens:::tl_cache_store(c("c", "d", "e"), list(raw(400), raw(400), raw(400)))
  expect_equal(held(), c("c", "d"))
  expect_equal(tidylens:::.tl_cache$bytes, 800)
})
