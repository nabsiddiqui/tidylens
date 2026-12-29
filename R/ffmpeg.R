# Reading video. Uses the ffmpeg program when it is installed, because it
# can jump straight to a frame and writes near-lossless JPEGs. Without it,
# the av package does the same work. Both give the same frames and times.

ffmpeg_path <- function() {
  opt <- getOption("tidylens.ffmpeg", TRUE)
  if (isFALSE(opt)) return("")
  if (is.character(opt)) return(opt)
  # One already on the computer goes first: it is usually newer and faster.
  path <- unname(Sys.which("ffmpeg"))
  if (!nzchar(path) && file.exists(own_ffmpeg())) path <- own_ffmpeg()
  if (!nzchar(path)) {
    cli::cli_inform(
      c("i" = "Run {.run tidylens::install_ffmpeg()} once for much faster extraction and sharper frames."),
      .frequency = "once", .frequency_id = "tidylens_ffmpeg"
    )
  }
  path
}

# Where install_ffmpeg() puts its copy.
own_ffmpeg <- function() {
  exe <- if (.Platform$OS.type == "windows") "ffmpeg.exe" else "ffmpeg"
  file.path(tools::R_user_dir("tidylens", "data"), exe)
}

# Pinned ffmpeg 6 builds: one self-contained program per system, with the
# SHA-256 of the unpacked file.
ffmpeg_release <- "https://github.com/eugeneware/ffmpeg-static/releases/download/b6.1.1/"

ffmpeg_build <- function(system = Sys.info()[["sysname"]], machine = Sys.info()[["machine"]]) {
  arm <- grepl("^(arm64|aarch64)$", machine, ignore.case = TRUE)
  intel <- grepl("^(x86[-_]64|amd64)$", machine, ignore.case = TRUE)
  name <- if (system == "Windows" && (arm || intel)) {
    "win32-x64"  # Windows on ARM runs Intel programs
  } else if (system %in% c("Darwin", "Linux") && (arm || intel)) {
    paste0(tolower(system), if (arm) "-arm64" else "-x64")
  } else {
    cli::cli_abort(c("No ready-made ffmpeg for {system} on {machine}.",
                     "i" = "See {.url https://ffmpeg.org/download.html}."))
  }
  sha256 <- c(
    "darwin-arm64" = "a90e3db6a3fd35f6074b013f948b1aa45b31c6375489d39e572bea3f18336584",
    "darwin-x64" = "ebdddc936f61e14049a2d4b549a412b8a40deeff6540e58a9f2a2da9e6b18894",
    "linux-arm64" = "6bb182d0d75d23028db82e9e4f723ca69b853d055698486e6984ddb2c06fb8ce",
    "linux-x64" = "e7e7fb30477f717e6f55f9180a70386c62677ef8a4d4d1a5d948f4098aa3eb99",
    "win32-x64" = "04e1307997530f9cf2fe35cba2ca7e8875ca91da02f89d6c7243df819c94ad00"
  )
  list(url = paste0(ffmpeg_release, "ffmpeg-", name, ".gz"), sha256 = sha256[[name]])
}

# Download and unpack a .gz program, and put it in place only if it is intact.
fetch_program <- function(url, sha256, dest) {
  dir.create(dirname(dest), recursive = TRUE, showWarnings = FALSE)
  packed <- tempfile(fileext = ".gz")
  unpacked <- paste0(dest, ".part")
  on.exit(unlink(c(packed, unpacked)), add = TRUE)

  # R gives up after 60 seconds by default, too short for a slow connection.
  old <- options(timeout = max(600, getOption("timeout")))
  on.exit(options(old), add = TRUE)
  tryCatch(
    suppressWarnings(utils::download.file(url, packed, mode = "wb", quiet = !interactive())),
    error = function(e) {
      cli::cli_abort("The download did not finish. Check your connection and try again.",
                     parent = e)
    }
  )

  from <- gzfile(packed, "rb")
  to <- file(unpacked, "wb")
  tryCatch(
    while (length(bytes <- readBin(from, "raw", 2^22)) > 0) writeBin(bytes, to),
    finally = {
      close(from)
      close(to)
    }
  )
  if (!identical(cli::hash_file_sha256(unpacked), sha256)) {
    cli::cli_abort("The download is damaged or has been changed. Nothing was installed.")
  }
  Sys.chmod(unpacked, "755")
  if (file.exists(dest)) unlink(dest)
  if (!file.rename(unpacked, dest)) cli::cli_abort("Could not write {.file {dest}}.")
  dest
}

#' Install ffmpeg for tidylens
#'
#' Downloads the free ffmpeg program into your personal R data folder, so that
#' tidylens reads video several times faster and saves sharper frames. You only
#' need to do this once. It needs no administrator rights and does not affect
#' other programs.
#'
#' @param overwrite Download again even if ffmpeg is already available?
#'   Default `FALSE`.
#'
#' @return Path to the ffmpeg program, invisibly.
#'
#' @details
#' The download is 19 to 29 MB and takes 45 to 82 MB on disk. It is ffmpeg
#' 6 from the [ffmpeg-static](https://github.com/eugeneware/ffmpeg-static)
#' project, for macOS, Windows, and Linux, checked against a known fingerprint
#' (SHA-256) before use. ffmpeg is distributed under the GPL license.
#'
#' If your computer already has ffmpeg, tidylens uses that one, and there is no
#' need to run this. To choose a particular ffmpeg, set
#' `options(tidylens.ffmpeg = "path/to/ffmpeg")`. To remove the installed copy,
#' delete the file whose path this function returns.
#'
#' @family video
#' @export
#' @examples
#' \dontrun{
#' install_ffmpeg()
#' }
install_ffmpeg <- function(overwrite = FALSE) {
  dest <- own_ffmpeg()
  found <- unname(Sys.which("ffmpeg"))
  if (!nzchar(found) && file.exists(dest)) found <- dest
  if (nzchar(found) && !overwrite) {
    cli::cli_alert_info("ffmpeg is already installed: {.file {found}}")
    return(invisible(found))
  }

  build <- ffmpeg_build()
  cli::cli_alert_info("Downloading ffmpeg...")
  fetch_program(build$url, build$sha256, dest)
  works <- suppressWarnings(system2(dest, "-version", stdout = FALSE, stderr = FALSE)) == 0
  if (!works) {
    unlink(dest)
    cli::cli_abort(c("The downloaded ffmpeg does not run on this computer, so it was removed.",
                     "i" = "See {.url https://ffmpeg.org/download.html} for other ways to install it."))
  }
  cli::cli_alert_success("Installed ffmpeg: {.file {dest}}")
  invisible(dest)
}

quote_arg <- function(x) {
  shQuote(x, type = if (.Platform$OS.type == "windows") "cmd" else "sh")
}

ffmpeg_flags <- c("-nostdin", "-v", "error", "-y")

run_ffmpeg <- function(args) {
  out <- suppressWarnings(
    system2(ffmpeg_path(), c(ffmpeg_flags, args), stdout = TRUE, stderr = TRUE)
  )
  if (is.null(attr(out, "status"))) return(invisible(TRUE))
  structure(FALSE, message = paste(utils::tail(out, 3), collapse = "\n"))
}

# A damaged file can still give usable frames, so only stop when there are none.
report_reading <- function(program, video, message, any_frames) {
  if (!any_frames) cli::cli_abort("{program} could not read {.file {video}}: {message}")
  cli::cli_warn("{program} reported a problem reading {.file {video}}; frames may be missing. {message}")
}

# -noautorotate matches av, so both routes give the same frames.
ffmpeg_input <- function(video) c("-noautorotate", "-i", quote_arg(video))

# Width of a pixel relative to its height. DVD and other anamorphic video has
# pixels that are not square.
pixel_aspect <- function(video) {
  if (!nzchar(ffmpeg_path())) {
    # av does not report it, but can make a picture that is this wide.
    ruler <- tempfile(fileext = ".png")
    on.exit(unlink(ruler))
    av_run(video, ruler, "png", "trim=end_frame=1,scale=w=round(10000*sar):h=2:eval=frame")
    img <- magick::image_read(ruler)
    width <- magick::image_info(img)$width
    magick::image_destroy(img)
    return(width / 10000)
  }
  # Without an output file ffmpeg only describes the video, then stops.
  out <- suppressWarnings(system2(ffmpeg_path(), c("-hide_banner", "-nostdin", "-i", quote_arg(video)),
                                  stdout = TRUE, stderr = TRUE))
  line <- grep("Stream #.*Video:", out, value = TRUE, useBytes = TRUE)[1]
  found <- regmatches(line, regexec("SAR ([0-9]+):([0-9]+)", line, useBytes = TRUE))[[1]]
  ratio <- as.numeric(found[2]) / as.numeric(found[3])
  if (is.finite(ratio) && ratio > 0) ratio else 1
}

# Run `write(pattern)`, which writes numbered images into a scratch folder,
# then move them to `<output_dir>/<prefix>_000001.<format>`, ...
collect_images <- function(output_dir, prefix, format, write) {
  if (!dir.exists(output_dir)) dir.create(output_dir, recursive = TRUE)
  scratch <- tempfile("tidylens_", tmpdir = output_dir)
  dir.create(scratch)
  on.exit(unlink(scratch, recursive = TRUE), add = TRUE)
  # A literal % in the folder name must not be read as a frame number.
  write(file.path(gsub("%", "%%", scratch, fixed = TRUE), paste0("%06d.", format)))
  files <- sort(list.files(scratch, full.names = TRUE))
  number <- as.integer(tools::file_path_sans_ext(basename(files)))
  paths <- file.path(output_dir, sprintf("%s_%06d.%s", prefix, number, format))
  moved <- file.rename(files, paths)
  paths[moved]
}

image_codec <- function(format) {
  switch(format, jpg = , jpeg = "mjpeg", format)
}

# JPEG always means BT.601 color, but most HD video is BT.709. Unconverted, its
# frames come out with shifted colors (about 3 of 255 levels too green). The
# candidates are tried in order: color as labelled in the file, unlabelled
# files (read as BT.601, like ffmpeg and ImageMagick do), and no conversion for
# pixel formats the filter cannot handle.
color_filters <- function(format) {
  if (!format %in% c("jpg", "jpeg")) return("null")
  # Equal primaries and transfer on both sides: convert the matrix and range only.
  to_jpeg <- paste0("iprimaries=bt709:itrc=bt709:primaries=bt709:trc=bt709:",
                    "space=bt470bg:range=pc")
  c(paste0("colorspace=", to_jpeg),
    paste0("colorspace=ispace=bt470bg:", to_jpeg),
    "null")
}

# The first candidate that works on the first frame.
pick_color_filter <- function(video, format) {
  candidates <- color_filters(format)
  for (candidate in utils::head(candidates, -1)) {
    if (run_ffmpeg(c(ffmpeg_input(video), "-map", "0:v:0", "-vf", quote_arg(candidate),
                     "-frames:v", "1", "-f", "null", "-"))) return(candidate)
  }
  candidates[length(candidates)]
}

# Run a filter on a video with av. Given a video as its input, av throws the
# time stamps away and numbers the frames as if they were evenly spaced from 0.
# So it gets a small blank picture instead, which is discarded, and ffmpeg's
# "movie" filter opens the video with its time stamps intact.
av_run <- function(video, output, codec, vfilter) {
  blank <- tempfile(fileext = ".png")
  on.exit(unlink(blank))
  magick::image_write(magick::image_blank(16, 16, "black"), blank, format = "png")
  # The path is read twice, as a filter option and as part of the filter chain.
  path <- enc2utf8(normalizePath(video, winslash = "/"))
  path <- gsub("([\\\\':])", "\\\\\\1", path)
  path <- gsub("([\\\\'\\[\\],;])", "\\\\\\1", path, perl = TRUE)
  # MPEG files start at an arbitrary time, not at 0.
  start <- if (grepl("\\.(ts|m2ts|mts|mpg|mpeg|vob)$", video, ignore.case = TRUE)) {
    "setpts=PTS-STARTPTS,"
  }
  chain <- paste0("[in]nullsink;movie=", path, ",", start, vfilter, "[out]")
  utils::capture.output(suppressMessages(suppressWarnings(
    av::av_encode_video(blank, output = output, framerate = 25, codec = codec,
                        vfilter = chain, verbose = 8L)  # fatal messages only
  )))
  invisible(TRUE)
}

# Keep `fps` frames per second, counted from 0 seconds. Until the picture
# starts, its first frame is repeated.
fps_filter <- function(fps) {
  sampled <- sprintf("fps=fps=%s:start_time=0", format(fps, digits = 15))
  # The movie filter does not say how long the last frame lasts, so repeat it to
  # mark the end.
  if (nzchar(ffmpeg_path())) sampled else paste0("tpad=stop=1:stop_mode=clone,", sampled)
}

# Write images with av. An unsuitable color filter fails on the first frame.
av_write_images <- function(video, pattern, format, vfilter) {
  pattern <- gsub("%%", "%", pattern, fixed = TRUE)
  for (color in color_filters(format)) {
    result <- tryCatch(
      av_run(video, pattern, image_codec(format), paste(vfilter, color, sep = ",")),
      error = identity
    )
    if (isTRUE(result)) return(invisible(TRUE))
    # Images were written before the error, so the film itself is damaged.
    if (length(list.files(dirname(pattern))) > 0) break
  }
  report_reading("av", video, conditionMessage(result), length(list.files(dirname(pattern))) > 0)
}

# Write the images of the frames `index` (1-based, increasing) of a video
# sampled at `fps`, named after their index.
av_grab_frames <- function(video, index, fps, pattern, format) {
  wanted <- paste0("eq(n\\,", index - 1L, ")", collapse = "+")
  av_write_images(video, pattern, format, paste0(fps_filter(fps), ",select='", wanted, "'"))
  # av numbers them 1, 2, 3, ... Going backwards never overwrites one.
  for (i in rev(seq_along(index))) {
    if (file.exists(sprintf(pattern, i))) {
      file.rename(sprintf(pattern, i), sprintf(pattern, index[i]))
    }
  }
  all(file.exists(sprintf(pattern, index)))
}

# Decode the whole video once, keeping `fps` frames per second.
write_frames <- function(video, output_dir, prefix, format, fps) {
  vfilter <- fps_filter(fps)
  collect_images(output_dir, prefix, format, function(pattern) {
    if (nzchar(ffmpeg_path())) {
      vfilter <- paste(vfilter, pick_color_filter(video, format), sep = ",")
      ok <- run_ffmpeg(c(ffmpeg_input(video), "-map", "0:v:0", "-vf", quote_arg(vfilter),
                         "-q:v", "2", quote_arg(pattern)))
      if (!ok) report_reading("ffmpeg", video, attr(ok, "message"), file.exists(sprintf(pattern, 1L)))
    } else {
      av_write_images(video, pattern, format, vfilter)
    }
  })
}

# Frame `index` (1-based) of a video sampled at `fps` is the last source frame
# before (index - 0.5) / fps seconds, the same one ffmpeg's fps filter picks.
# Jumping there takes about 10 ms instead of decoding everything before it.
# `look_back` lists how many seconds before that moment to search, in turn, for
# videos with an uneven frame rate. Returns whether every frame was found.
grab_frames <- function(video, index, fps, paths, look_back) {
  end <- floor((index - 0.5) / fps * 1e6) / 1e6
  color <- pick_color_filter(video, tools::file_ext(paths[1]))
  missing <- seq_along(index)
  grab <- function(ix, window) {
    from <- pmax(0, end[ix] - window)
    inputs <- sprintf("-threads 4 -ss %.6f -t %.6f -noautorotate -i %s",
                      from, end[ix] - from + 0.25, quote_arg(video))
    # -t is imprecise and counts from the first frame found, which may lie
    # past a gap, so it only stops the reading; `select` sets the exact end.
    # Each frame in the window overwrites the last, leaving the final one.
    vfilter <- sprintf("select=lt(t\\,%.6f),%s", end[ix], color)
    outputs <- sprintf("-map %d:v:0 -vf %s -q:v 2 -update 1 %s",
                       seq_along(ix) - 1L, quote_arg(vfilter), quote_arg(paths[ix]))
    # A run that stops early leaves images from before the wanted moment.
    if (!run_ffmpeg(c("-copyts", "-start_at_zero", inputs, outputs))) unlink(paths[ix])
  }
  for (window in look_back) {
    # Batches of 8 with 4 threads each stay under 2 GB of memory on 4K film.
    for (ix in split(missing, ceiling(seq_along(missing) / 8))) grab(ix, window)
    missing <- missing[!file.exists(paths[missing])]
    if (length(missing) == 0) return(TRUE)
  }
  # One frame that cannot be found stops its whole batch, so try one by one.
  for (i in missing) grab(i, max(look_back))
  missing <- missing[!file.exists(paths[missing])]
  if (length(missing) == 0) return(TRUE)
  # Nothing all the way back to 0 seconds: the picture starts later than the
  # sound. Use the first picture, as a full pass does.
  if (any(end[missing] > max(look_back))) return(FALSE)
  first <- missing[1]
  run_ffmpeg(c(ffmpeg_input(video), "-map", "0:v:0", "-vf", quote_arg(color),
               "-frames:v", "1", "-q:v", "2", "-update", "1", quote_arg(paths[first])))
  for (i in missing[-1]) file.copy(paths[first], paths[i])
  all(file.exists(paths[missing]))
}

# Encoder I-frames, decoding nothing else.
write_keyframes <- function(video, output_dir, prefix, format) {
  collect_images(output_dir, prefix, format, function(pattern) {
    if (nzchar(ffmpeg_path())) {
      color <- pick_color_filter(video, format)
      args <- function(sync) {
        c("-skip_frame", "nointra", ffmpeg_input(video), "-map", "0:v:0",
          "-vf", quote_arg(color), sync, "-q:v", "2", quote_arg(pattern))
      }
      # ffmpeg 5.1 renamed -vsync to -fps_mode.
      if (run_ffmpeg(args(c("-fps_mode", "passthrough")))) return()
      if (run_ffmpeg(args(c("-vsync", "passthrough")))) return()
    }
    av_write_images(video, pattern, format, "select='eq(pict_type,I)'")
  })
}

# Read a video as small RGB frames, without writing images. `fn` receives raw
# bytes (r, g, b, r, g, b, ...) and the number of frames in them, chunk by chunk.
# ffmpeg sends them through a pipe. av cannot, so it writes them to one temporary
# file first: up to about 2 GB for each hour of film.
stream_rgb <- function(video, width, height, fps, downsample, fn, chunk = 128L) {
  scale <- min(1, downsample / max(width, height))
  w <- max(1L, as.integer(round(width * scale)))
  h <- max(1L, as.integer(round(height * scale)))
  # Averaging every source pixel keeps grain and noise out of the scores.
  vfilter <- sprintf("%s,scale=%d:%d:flags=area", fps_filter(fps), w, h)
  header <- 0L
  if (nzchar(ffmpeg_path())) {
    program <- "ffmpeg"
    # "fatal" hides the many messages a slightly damaged film would print.
    cmd <- paste(c(quote_arg(ffmpeg_path()), "-nostdin", "-v", "fatal", ffmpeg_input(video),
                   "-map", "0:v:0", "-vf", quote_arg(vfilter),
                   "-f", "rawvideo", "-pix_fmt", "rgb24", "-"), collapse = " ")
    con <- pipe(cmd, "rb")
  } else {
    program <- "av"
    pixels <- tempfile(fileext = ".rgb")
    on.exit(unlink(pixels), add = TRUE)
    result <- tryCatch(av_run(video, pixels, "ppm", vfilter), error = identity)
    if (!isTRUE(result)) {
      report_reading("av", video, conditionMessage(result), isTRUE(file.size(pixels) > 0))
    }
    # Each frame is a PPM image: a short text header, then the pixels.
    header <- nchar(sprintf("P6\n%d %d\n255\n", w, h))
    con <- file(pixels, "rb")
  }
  open <- TRUE
  on.exit(if (open) close(con), add = TRUE)

  frame_bytes <- 3L * w * h
  total <- 0L
  repeat {
    bytes <- readBin(con, "raw", n = (header + frame_bytes) * chunk)
    n <- length(bytes) %/% (header + frame_bytes)
    if (n == 0L) break
    bytes <- bytes[seq_len((header + frame_bytes) * n)]
    if (header > 0L) {
      dim(bytes) <- c(header + frame_bytes, n)
      bytes <- as.vector(bytes[-seq_len(header), ])
    }
    fn(bytes, n)
    total <- total + n
  }
  open <- FALSE
  status <- close(con)
  if (total == 0L || (!is.null(status) && status != 0L)) {
    report_reading(program, video, "", total > 0L)
  }
  invisible(total)
}
