#' Video Frame Extraction Functions
#'
#' Functions for extracting frames from video files.
#'
#' @name video
#' @keywords internal
NULL

#' Extract frames from a video
#'
#' Extract frames from a video file at a regular interval. Returns a tl_frames
#' tibble with a `video_source` column tracking the original video.
#'
#' @param video_path Path to video file (single file or vector of paths).
#' @param every Extract one frame every `every` seconds. Default 1 (one frame
#'   per second). Internally converted to `fps = 1 / every`. Mutually exclusive
#'   with `fps`.
#' @param output_dir Directory to save extracted frames. Default is a new
#'   temporary directory for each call, so extracting a second video does not
#'   overwrite the frames of the first.
#' @param fps Frames per second to extract. Mutually exclusive with `every`.
#'   Provided for advanced use; prefer `every` for readability.
#' @param format Output image format. Default `"jpg"`.
#' @param prefix Filename prefix for extracted frames. Default `"frame"`.
#'
#' @return A tl_frames tibble of extracted frames with additional column:
#'   - `video_source`: Path to the original video file.
#'
#' @details
#' Each frame comes from the middle of its interval. With `every = 5` the frames
#' are from about 2.5, 7.5, 12.5, ... seconds, so frame `i` was on screen at
#' `(i - 0.5) * every` seconds.
#'
#' `aspect_ratio` is the shape of the picture as shown on screen. For video with
#' non-square pixels, such as DVDs, it differs from `width / height`.
#'
#' @family video
#' @export
#' @examples
#' \dontrun{
#' # Extract one frame every 5 seconds
#' frames <- video_extract_frames_by_seconds("video.mp4", every = 5)
#'
#' # Extract one frame per second
#' frames <- video_extract_frames_by_seconds("video.mp4", every = 1)
#'
#' # Extract from multiple videos
#' frames <- video_extract_frames_by_seconds(c("video1.mp4", "video2.mp4"), every = 2)
#' }
video_extract_frames_by_seconds <- function(video_path,
                                 every = 1,
                                 output_dir = tempfile("tidylens_"),
                                 fps = NULL,
                                 format = "jpg",
                                 prefix = "frame") {

  # Only one of every/fps may be specified. Use missing() so an internal
  # caller passing fps= doesn't trip the guard against every's default value.
  if (!missing(every) && !is.null(fps)) {
    cli::cli_abort("Specify {.arg every} or {.arg fps}, not both.")
  }
  if (is.null(fps)) {
    if (!is.numeric(every) || length(every) != 1 || every <= 0) {
      cli::cli_abort("{.arg every} must be a positive number of seconds.")
    }
    fps <- 1 / every
  }

  # Handle multiple videos
  if (length(video_path) > 1) {
    all_frames <- lapply(seq_along(video_path), function(i) {
      vp <- video_path[i]
      pfx <- paste0(prefix, "_v", i)
      video_extract_frames_by_seconds(
        vp,
        output_dir = output_dir,
        fps = fps,
        format = format,
        prefix = pfx
      )
    })
    result <- dplyr::bind_rows(all_frames)
    class(result) <- c("tl_frames", class(result)[class(result) != "tl_frames"])
    return(result)
  }

  info <- video_get_info(video_path)
  cli::cli_alert_info(
    "Video: {info$total_frames} frames, {round(info$fps, 1)} fps, {round(info$duration, 1)}s"
  )
  cli::cli_alert_info("Extracting frames at {signif(fps, 4)} fps...")

  paths <- NULL
  # Jumping from frame to frame beats decoding everything once they are at
  # least 5 seconds apart. Both ways give identical files.
  # The number of frames must be certain: with an uneven frame rate or a longer
  # sound track the two lengths disagree, and a full pass has to count. The same
  # goes for a length so close to a rounding point that either count could be right.
  count <- round(c(video_stream_seconds(info), info$duration) * fps + c(-0.1, 0.1))
  if (fps <= 1 / 5 && count[1] == count[2] && nzchar(ffmpeg_path())) {
    index <- seq_len(max(1, count[1]))
    all_found <- FALSE
    paths <- collect_images(output_dir, prefix, format, function(pattern) {
      all_found <<- grab_frames(video_path, index, fps, sprintf(pattern, index),
                                look_back = 3 / native_fps(info))
    })
    # Uneven frame rate: only a full pass finds the right frames.
    if (!all_found) paths <- NULL
  }
  paths <- paths %||% write_frames(video_path, output_dir, prefix, format, fps)

  cli::cli_alert_success("Extracted {length(paths)} frames")

  result <- load_frame_files(paths, same_size = TRUE, pixel_aspect = pixel_aspect(video_path))
  result$video_source <- normalizePath(video_path, mustWork = FALSE)
  
  result
}

#' Download video from URL
#'
#' Download a video file from a URL to a local file. Supports common video
#' hosting sites and direct video URLs.
#'
#' @param url URL of the video to download.
#' @param destfile Path to save the video. If `NULL`, uses temp directory.
#' @param overwrite Overwrite existing file? Default `FALSE`.
#'
#' @return Path to the downloaded video file invisibly.
#'
#' @details
#' For YouTube and other sites that require yt-dlp, install it first:
#' - macOS: `brew install yt-dlp`
#' - Linux: `pip install yt-dlp`
#' - Windows: `winget install yt-dlp`
#'
#' For direct video URLs (e.g., .mp4 files), uses base R `download.file()`.
#'
#' @family video
#' @export
#' @examples
#' \dontrun{
#' # Download from direct URL
#' video_download("https://example.com/video.mp4", "local_video.mp4")
#'
#' # Download multiple videos
#' urls <- c("https://example.com/video1.mp4", "https://example.com/video2.mp4")
#' videos <- sapply(urls, video_download)
#' }
video_download <- function(url, destfile = NULL, overwrite = FALSE) {
  # Generate destfile if not provided
  if (is.null(destfile)) {
    # Extract filename from URL or generate one
    url_basename <- basename(sub("\\?.*$", "", url))
    if (!grepl("\\.(mp4|mkv|webm|avi|mov)$", url_basename, ignore.case = TRUE)) {
      url_basename <- paste0("video_", format(Sys.time(), "%Y%m%d_%H%M%S"), ".mp4")
    }
    destfile <- file.path(tempdir(), url_basename)
  }
  
  # Check if file exists
  if (file.exists(destfile) && !overwrite) {
    cli::cli_alert_info("File already exists: {.file {destfile}}")
    return(invisible(destfile))
  }
  
  # Check if it's a direct video URL or needs yt-dlp
  is_direct_url <- grepl("\\.(mp4|mkv|webm|avi|mov)$", url, ignore.case = TRUE)
  
  if (is_direct_url) {
    # Direct download
    cli::cli_alert_info("Downloading video from: {.url {url}}")
    tryCatch({
      utils::download.file(url, destfile, mode = "wb", quiet = FALSE)
      cli::cli_alert_success("Downloaded to: {.file {destfile}}")
    }, error = function(e) {
      cli::cli_abort("Failed to download: {e$message}")
    })
  } else {
    # Try yt-dlp for YouTube and other sites
    yt_dlp <- Sys.which("yt-dlp")
    
    if (yt_dlp == "") {
      cli::cli_abort(c(
        "yt-dlp is required for this URL type.",
        "i" = "Install with: {.code brew install yt-dlp} (macOS)",
        "i" = "Or: {.code pip install yt-dlp} (Python)",
        "i" = "Or provide a direct video URL ending in .mp4, .webm, etc."
      ))
    }
    
    cli::cli_alert_info("Downloading video with yt-dlp...")
    
    # Use yt-dlp to download
    result <- system2(
      yt_dlp,
      args = c("-o", shQuote(destfile), "--format", "best[ext=mp4]/best", shQuote(url)),
      stdout = TRUE,
      stderr = TRUE
    )
    
    if (!file.exists(destfile)) {
      # yt-dlp may add extension
      possible_files <- list.files(dirname(destfile), 
                                   pattern = paste0("^", tools::file_path_sans_ext(basename(destfile))),
                                   full.names = TRUE)
      if (length(possible_files) > 0) {
        destfile <- possible_files[1]
      } else {
        cli::cli_abort("Download failed. yt-dlp output: {paste(result, collapse = '\n')}")
      }
    }
    
    cli::cli_alert_success("Downloaded to: {.file {destfile}}")
  }
  
  invisible(destfile)
}

# Containers without a frame count or frame rate report 0 or NA.
native_fps <- function(info) {
  if (is.finite(info$fps) && info$fps > 0) info$fps else 25
}

# Length of the picture track, which can be shorter than the sound.
video_stream_seconds <- function(info) {
  frames <- info$total_frames
  if (!is.finite(frames) || frames <= 0) return(info$duration)
  min(info$duration, frames / native_fps(info))
}

#' Get video information
#'
#' Retrieve metadata about a video file as a tibble.
#'
#' @param video_path Path to video file.
#'
#' @return A tibble with one row containing video metadata:
#'   - `source`: Path to the video file.
#'
#'   - `duration`: Video duration in seconds.
#'
#'   - `fps`: Frames per second.
#'
#'   - `width`: Video width in pixels.
#'
#'   - `height`: Video height in pixels.
#'
#'   - `total_frames`: Total number of frames.
#'
#'   - `codec`: Video codec.
#'
#' @family video
#' @export
video_get_info <- function(video_path) {
  if (!requireNamespace("av", quietly = TRUE)) {
    cli::cli_abort("Package {.pkg av} is required for video processing.")
  }

  if (!file.exists(video_path)) {
    cli::cli_abort("Video file not found: {.file {video_path}}")
  }

  info <- av::av_media_info(video_path)
  video <- info$video

  if (nrow(video) == 0) {
    cli::cli_abort("No video stream found in {.file {video_path}}")
  }

  tibble::tibble(
    source = video_path,
    duration = info$duration,
    fps = video$framerate[1],
    width = video$width[1],
    height = video$height[1],
    total_frames = video$frames[1],
    codec = video$codec[1]
  )
}

#' Sample frames from video
#'
#' Extract frames at regular intervals to create a summary of the video.
#'
#' @param video_path Path to video file.
#' @param n Number of frames to extract (evenly spaced).
#' @param output_dir Directory to save extracted frames.
#' @param format Output image format. Default `"jpg"`.
#'
#' @return A tl_frames tibble of sampled frames.
#'
#' @family video
#' @export
video_extract_frames_evenly <- function(video_path,
                                n = 10,
                                output_dir = tempfile("tidylens_"),
                                format = "jpg") {
  info <- video_get_info(video_path)

  sample_at <- function(fps) {
    video_extract_frames_by_seconds(video_path, output_dir = output_dir,
                                    fps = fps, format = format)
  }

  # Calculate fps to match approximately n frames
  fps_needed <- n / video_stream_seconds(info)
  frames <- sample_at(fps_needed)
  # The picture was shorter than the file says: sample densely enough for n.
  if (nrow(frames) > 0 && nrow(frames) < n) {
    frames <- sample_at(fps_needed * n / (nrow(frames) - 0.5))
  }

  # Select exact n frames if we got more
  if (nrow(frames) > n) {
    indices <- round(seq(1, nrow(frames), length.out = n))
    frames <- frames[indices, ]
  }

  frames
}

#' Detect shot changes in a sequence of frames
#'
#' Detects shot boundaries (cuts) by measuring how much the picture changes
#' between consecutive frames. See Details for the three available measures.
#'
#' @param frames A tl_frames tibble. An unreadable frame is treated as a repeat
#'   of the frame before it.
#' @param method Shot-detection method: `"adaptive"` (default), `"content"`,
#'   or `"histogram"` (original pre-1.x behaviour).
#' @param threshold Threshold for the histogram and content methods. Higher =
#'   fewer cuts. `NULL` (default) uses 0.5 for `"histogram"` (0-1 scale) and 27
#'   for `"content"` (0-255 scale, the PySceneDetect default).
#' @param adaptive_threshold Adaptive ratio cutoff (adaptive method). Default 3.0.
#' @param window Rolling-mean half-width in frames (adaptive method). Default 2.
#' @param min_content_val Minimum absolute HSV score to register a cut
#'   (adaptive method). Default 15.
#' @param min_scene_len Minimum gap between cuts, in frames. Suppresses
#'   flash/strobe; set to 0 to disable. Default 0.
#' @param bins Histogram bins per channel (histogram method). Default 16.
#' @param downsample Max dimension for resizing before analysis. Default 100.
#'
#' @return A tibble with detected shot boundaries:
#'   - `shot_id`: Sequential shot number.
#'
#'   - `start_frame`: First frame index of the shot.
#'
#'   - `end_frame`: Last frame index of the shot.
#'
#'   - `start_id`: ID of first frame.
#'
#'   - `end_id`: ID of last frame.
#'
#'   - `n_frames`: Number of frames in the shot.
#'
#' @details
#' Three methods are supported, selected via `method`:
#'
#' - `"histogram"` (original): normalised RGB color histograms compared with
#'   a chi-squared distance; a cut is reported wherever the distance exceeds
#'   `threshold`. Reproduces the pre-1.x default bit-for-bit.
#' - `"content"`: HSV mean absolute pixel distance, adapted from the
#'   PySceneDetect ContentDetector score; cut where `score >= threshold`. Scores
#'   are on the 0-255 scale, so `threshold` here is independent of the histogram
#'   scale. Two things differ from PySceneDetect: hue is on the same 0-255 scale
#'   as saturation and value (there it is 0-179), and hue differences go the
#'   short way around the color circle. Scores are therefore close to
#'   PySceneDetect's but not equal.
#' - `"adaptive"` (default): same HSV score, but the threshold is not fixed.
#'   For each frame `t`, `ratio = score_t / mean(score over +/- window frames,
#'   excluding t)`. A cut is reported when `ratio >= adaptive_threshold`
#'   *and* `score_t >= min_content_val`. Self-calibrates to local pacing, so
#'   it suppresses false cuts from fast camera motion / lighting flicker that
#'   a single global threshold cannot.
#'
#' All three look for abrupt cuts. A fade or dissolve changes the picture a little
#' at a time, so the shots on either side of it are usually reported as one.
#'
#' `min_scene_len` (frames) suppresses cuts closer than this to the previous
#' accepted cut — a flash/strobe guard. Set to 0 to disable.
#'
#' The per-frame scores are attached as attribute `"frame_differences"` for
#' inspection; the method is attached as attribute `"method"`.
#'
#' @references
#' Castellano, B. PySceneDetect ContentDetector / AdaptiveDetector.
#' <https://www.scenedetect.com/docs/latest/api/detectors.html>
#'
#' Lienhart, R. (2001). Reliable Transition Detection in Videos.
#' <https://doi.org/10.1145/500141.500149>
#'
#' @family video
#' @export
detect_shot_changes <- function(frames,
                                 method = c("adaptive", "content", "histogram"),
                                threshold = NULL,
                                adaptive_threshold = 3.0,
                                window = 2,
                                min_content_val = 15,
                                min_scene_len = 0,
                                bins = 16,
                                downsample = 100) {
  n <- nrow(frames)

  if (n < 2) {
    cli::cli_abort("Need at least 2 frames to detect shot changes.")
  }

  method <- match.arg(method)

  cli::cli_alert_info("Detecting shot boundaries ({method})...")
  diffs <- score_files(frames, method, bins, downsample)
  find_shots(diffs, frames$id, method, threshold, adaptive_threshold, window,
             min_content_val, min_scene_len)
}

# ---- internals -------------------------------------------------------------

# Turn change scores into a tibble of shots. diffs[i] is the change between
# frames i and i + 1.
find_shots <- function(diffs, ids, method, threshold, adaptive_threshold, window,
                       min_content_val, min_scene_len) {
  n <- length(ids)
  if (is.null(threshold)) threshold <- if (method == "content") 27 else 0.5

  if (method == "adaptive") {
    cuts <- adaptive_cuts(diffs, adaptive_threshold, window, min_content_val)
  } else if (method == "content") {
    cuts <- which(diffs >= threshold)
  } else {
    cuts <- which(diffs > threshold)
  }

  # Enforce minimum shot length (flash/strobe guard)
  if (is.numeric(min_scene_len) && length(min_scene_len) == 1 &&
      !is.na(min_scene_len) && min_scene_len > 0 && length(cuts) > 0) {
    keep <- logical(length(cuts))
    keep[1] <- TRUE
    last <- cuts[1]
    for (k in seq_along(cuts)[-1]) {
      if (cuts[k] - last >= min_scene_len) {
        keep[k] <- TRUE
        last <- cuts[k]
      }
    }
    cuts <- cuts[keep]
  }

  starts <- c(1L, as.integer(cuts) + 1L)
  ends <- c(as.integer(cuts), n)
  shots <- tibble::tibble(
    shot_id = seq_along(starts),
    start_frame = starts,
    end_frame = ends,
    start_id = ids[starts],
    end_id = ids[ends],
    n_frames = ends - starts + 1L
  )
  attr(shots, "frame_differences") <- diffs
  attr(shots, "method") <- method

  cli::cli_alert_success("Detected {nrow(shots)} shots from {n} frames")

  shots
}

# Change scores between the consecutive frames of one block of pixels: raw or
# integer RGB triplets for `n` frames of equal size.
score_block <- function(rgb, n, method, bins) {
  if (n < 2L) return(numeric(0))
  rgb <- as.integer(rgb)
  dim(rgb) <- c(3L, length(rgb) / 3L)
  r <- rgb[1L, ]
  g <- rgb[2L, ]
  b <- rgb[3L, ]
  if (method == "histogram") histogram_scores(r, g, b, n, bins) else hsv_scores(r, g, b, n)
}

# Chi-squared distance between normalised RGB color histograms (0-1).
histogram_scores <- function(r, g, b, n, bins) {
  bin <- as.integer(floor(0:255 / (256 / bins)))
  column <- rep(seq_len(n) - 1L, each = length(r) / n) * bins + 1L
  count <- function(x) matrix(tabulate(bin[x + 1L] + column, bins * n), bins, n)
  h <- rbind(count(r), count(g), count(b)) / (3 * length(r) / n)
  prev <- h[, -n, drop = FALSE]
  curr <- h[, -1, drop = FALSE]
  colSums((prev - curr)^2 / pmax(prev + curr, 1e-12)) / 2
}

# Adapted from the PySceneDetect ContentDetector score: mean of per-channel
# mean(|delta|), with hue, saturation and value all on a 0-255 scale.
# ponytail: equal channel weights, no edge component (heavier; skip until measured need).
hsv_scores <- function(r, g, b, n) {
  v <- pmax.int(r, g, b)
  delta <- v - pmin.int(r, g, b)
  s <- 255 * delta / pmax.int(v, 1L)
  h <- hue_degrees(r, g, b, v, delta) * (256 / 360)
  np <- length(r) / n
  first_frame <- seq_len(np)
  last_frame <- np * (n - 1L) + first_frame
  change <- function(x) abs(x[-first_frame] - x[-last_frame])
  dh <- change(h)
  # Hue is a circle: 0 and 256 are the same red.
  total <- pmin.int(dh, 256 - dh) + change(s) + change(v)
  dim(total) <- c(np, n - 1L)
  colMeans(total) / 3
}

# Scores for frames saved as image files.
score_files <- function(frames, method, bins, downsample) {
  pixels <- map_images(frames, function(px) {
    as.raw(rbind(px$r, px$g, px$b))
  }, downsample = downsample, msg = "Reading frames")
  failed <- vapply(pixels, is.null, logical(1))
  if (all(failed)) cli::cli_abort("None of the frames could be read.")
  good <- which(!failed)
  pixels <- pixels[good[pmax(1L, findInterval(seq_along(pixels), good))]]

  n <- length(pixels)
  size <- lengths(pixels)
  # A change of frame size is always a cut.
  diffs <- rep(if (method == "histogram") 1 else 255, n - 1L)
  first <- 1L
  while (first < n) {
    last <- min(n, first + 128L)
    other <- which(size[first:last] != size[first])
    if (length(other) > 0) last <- first + other[1] - 2L
    if (last > first) {
      diffs[first:(last - 1L)] <- score_block(unlist(pixels[first:last]),
                                              last - first + 1L, method, bins)
    }
    first <- if (length(other) > 0) last + 1L else last
  }
  diffs
}

# Scores for a video, read straight from the file without saving images.
score_video <- function(video_path, info, fps, method, bins = 16, downsample = 100) {
  diffs <- list()
  tail_frame <- raw(0)
  cores <- resolve_cores(n = 128L)
  stream_rgb(video_path, info$width, info$height, fps, downsample, function(bytes, n) {
    size <- length(bytes) / n
    block <- c(tail_frame, bytes)
    n_block <- length(block) / size
    # Neighbouring pieces share one frame, so no pair is skipped.
    score_piece <- function(pairs) {
      frames <- c(pairs, pairs[length(pairs)] + 1L)
      bytes <- block[((frames[1] - 1) * size + 1):(frames[length(frames)] * size)]
      score_block(bytes, length(frames), method, bins)
    }
    if (n_block > 1) {
      pieces <- parallel::splitIndices(n_block - 1L, min(cores, ceiling(n_block / 32)))
      scores <- if (length(pieces) > 1) {
        parallel::mclapply(pieces, score_piece, mc.cores = cores)
      } else {
        lapply(pieces, score_piece)
      }
      diffs[[length(diffs) + 1L]] <<- unlist(scores)
    }
    tail_frame <<- bytes[((n - 1) * size + 1):(n * size)]
  }, chunk = 128L * cores)
  as.numeric(unlist(diffs))
}

# Adaptive cut selection from a score vector: a cut at position t when
# ratio = score_t / mean(neighbours +/- window, excluding t) >= threshold
# AND score_t >= min_content_val. Position t indexes `diffs` (between t and t+1).
adaptive_cuts <- function(diffs, adaptive_threshold, window, min_content_val) {
  m <- length(diffs)
  if (m == 0) return(integer(0))

  # Vectorised rolling mean over +/- window neighbours (excluding self) using
  # prefix sums, so selection is O(m) rather than a growing c() loop.
  prefix <- c(0, cumsum(diffs))
  idx <- seq_len(m)
  lo <- pmax(1L, idx - window)
  hi <- pmin(m, idx + window)
  n_nb <- hi - lo
  sum_nb <- (prefix[hi + 1L] - prefix[lo]) - diffs
  mu <- ifelse(n_nb > 0, sum_nb / pmax(n_nb, 1L), 0)
  # The prefix sums leave rounding errors, so a still picture is not exactly 0.
  ratio <- ifelse(abs(mu) < 1e-6, 255.0, pmin(diffs / ifelse(mu == 0, 1, mu), 255.0))
  cuts <- idx[diffs >= min_content_val & n_nb > 0 & ratio >= adaptive_threshold]
  as.integer(cuts)
}

#' Extract shots from video with timing
#'
#' Analyze a video file directly to detect shots and return timing information.
#' This is a convenience function that combines frame extraction, shot detection,
#' and timing calculation in one step.
#'
#' ## How it works (ELI5)
#' This function watches the video and notices when the scene changes (like when
#' a movie cuts from one camera angle to another). It tells you when each shot
#' starts and ends in seconds, plus how long it lasts.
#'
#' @param video_path Path to video file.
#' @param fps Frames per second to analyze. The default, `NULL`, analyzes every
#'   frame, so cuts are placed on the exact frame and short shots are not missed.
#'   A low number such as 2 is only a little faster and misses many cuts in
#'   fast-cut films.
#' @param method Shot-detection method: `"adaptive"` (default), `"content"`, or
#'   `"histogram"` (pre-1.x behaviour). See [detect_shot_changes()].
#' @param threshold Shot detection threshold (histogram & content methods). Higher = fewer cuts.
#'   `NULL` (default) picks a value suited to the method; see [detect_shot_changes()].
#' @param adaptive_threshold Adaptive ratio cutoff (adaptive method). Default 3.0.
#' @param window Rolling-mean half-width (adaptive method). Default 2.
#' @param min_content_val Minimum absolute HSV score to cut (adaptive method). Default 15.
#' @param min_scene_len Minimum gap between cuts, in analysis frames. By default the gap
#'   is derived from `fps` (about 0.25 s) to suppress flash/strobe; set to 0 to disable.
#' @param output_dir Directory for the representative frames. Default is a new
#'   temporary directory for each call.
#' @param position Which frame to keep for each shot: `"first"`, `"middle"`,
#'   or `"last"`. Default `"middle"`.
#' @param prefix Filename prefix for extracted frames. Default `"frame"`. With
#'   several videos, `_v1`, `_v2`, ... is appended so their frames stay separate.
#'
#' @return A tibble with one row per shot containing:
#'   - `shot_id`: Sequential shot number.
#'
#'   - `start_time`: Start time in seconds.
#'
#'   - `end_time`: End time in seconds.
#'
#'   - `duration`: Shot duration in seconds.
#'
#'   - `start_frame`: Frame index of start.
#'
#'   - `end_frame`: Frame index of end.
#'
#'   - `n_frames`: Number of frames in shot.
#'
#'   - `local_path`: Path to representative frame image.
#'
#' @details
#' The shot detection algorithm is forwarded to [detect_shot_changes()]; see
#' that function for the full method catalogue. The default `"adaptive"` method
#' self-calibrates to local pacing and is more robust to fast motion and
#' lighting changes than the original fixed-threshold histogram detector.
#'
#' @references
#' Chi-squared histogram comparison is a standard technique in video analysis.
#' See: Lienhart, R. (2001). Reliable Transition Detection in Videos.
#' <https://doi.org/10.1145/500141.500149>
#'
#' @family video
#' @export
video_extract_shots <- function(video_path,
                                fps = NULL,
                                method = c("adaptive", "content", "histogram"),
                                threshold = NULL,
                                adaptive_threshold = 3.0,
                                window = 2,
                                min_content_val = 15,
                                min_scene_len = NULL,
                                output_dir = tempfile("tidylens_"),
                                position = "middle",
                                prefix = "frame") {

  # Handle multiple videos
  if (length(video_path) > 1) {
    all_shots <- lapply(seq_along(video_path), function(i) {
      video_extract_shots(
        video_path[i],
        fps = fps,
        method = method,
        threshold = threshold,
        adaptive_threshold = adaptive_threshold,
        window = window,
        min_content_val = min_content_val,
        min_scene_len = min_scene_len,
        output_dir = output_dir,
        position = position,
        prefix = paste0(prefix, "_v", i)
      )
    })
    result <- dplyr::bind_rows(all_shots)
    # Renumber shot_id across all videos
    result$shot_id <- seq_len(nrow(result))
    class(result) <- c("tl_frames", class(result)[class(result) != "tl_frames"])
    return(result)
  }

  if (!position %in% c("first", "middle", "last")) {
    cli::cli_abort("{.arg position} must be {.val first}, {.val middle}, or {.val last}.")
  }
  method <- match.arg(method)

  info <- video_get_info(video_path)
  duration <- info$duration
  if (is.null(fps)) fps <- native_fps(info)
  # ponytail: derive a ~0.25 s flash/strobe guard from the analysis fps unless overridden.
  if (is.null(min_scene_len)) min_scene_len <- max(1L, round(fps * 0.25))

  cli::cli_alert_info("Video: {round(duration, 1)}s at {round(info$fps, 1)} fps")
  cli::cli_alert_info("Detecting shot boundaries ({method}) at {signif(fps, 4)} fps...")

  diffs <- score_video(video_path, info, fps, method)
  ids <- sprintf("%s_%06d", prefix, seq_len(length(diffs) + 1L))
  shots <- find_shots(diffs, ids, method, threshold, adaptive_threshold, window,
                      min_content_val, min_scene_len)

  # Calculate timing based on analysis fps
  # Each frame represents 1/fps seconds
  time_per_frame <- 1 / fps

  shots$start_time <- (shots$start_frame - 1) * time_per_frame
  shots$end_time <- shots$end_frame * time_per_frame
  shots$duration <- shots$end_time - shots$start_time

  # Ensure end_time doesn't exceed video duration
  shots$end_time <- pmin(shots$end_time, duration)
  shots$duration <- shots$end_time - shots$start_time

  # Get representative frame for each shot
  frame_indices <- switch(
    position,
    "first" = shots$start_frame,
    "last" = shots$end_frame,
    "middle" = as.integer((shots$start_frame + shots$end_frame) / 2)
  )

  # Only now fetch full-size images, one per shot.
  all_found <- FALSE
  paths <- collect_images(output_dir, prefix, "jpg", function(pattern) {
    all_found <<- if (nzchar(ffmpeg_path())) {
      grab_frames(video_path, frame_indices, fps, sprintf(pattern, frame_indices),
                  look_back = c(3 / native_fps(info), 10, 120))
    } else {
      av_grab_frames(video_path, frame_indices, fps, pattern, "jpg")
    }
  })
  if (!all_found) cli::cli_abort("Could not read every shot's frame from {.file {video_path}}.")
  shot_frames <- load_frame_files(paths, same_size = TRUE,
                                  pixel_aspect = pixel_aspect(video_path))
  shot_frames$video_source <- normalizePath(video_path, mustWork = FALSE)

  # Combine representative frame's tl_frames columns with shot timing columns
  shot_cols <- shots[, c("shot_id", "start_time", "end_time", "duration",
                         "start_frame", "end_frame", "n_frames")]
  # (shot_frames already carries video_source)
  result <- dplyr::bind_cols(shot_frames, shot_cols)

  # Add the tl_frames class so frame_extract_* functions work on it
  class(result) <- c("tl_frames", class(result))

  cli::cli_alert_success("Extracted {nrow(result)} shots with timing")

  result
}

#' Extract keyframes (I-frames) from a video
#'
#' Extract the encoder's intra-coded frames (I-frames / keyframes) directly
#' from the video file. Keyframes are full-quality stills embedded by the
#' encoder; their positions only loosely correlate with semantic scene
#' changes, so this is a fast, lightweight alternative to shot detection when
#' you want high-quality representative stills without running the full
#' shot-boundary pipeline.
#'
#' ## Keyframes vs shot frames (ELI5)
#'
#' - `video_extract_shots()` runs tidylens's own shot detection and picks one
#'   representative frame per detected shot. Slow, semantic.
#' - `video_extract_keyframes()` reads the encoder's pre-existing I-frames
#'   straight from the file. Fast, no shot detection, but the positions are
#'   decided by the codec (typically every 1-2 seconds), not by content.
#'
#' @param video_path Path to video file (single file or vector of paths).
#' @param output_dir Directory to save extracted keyframes. Default is a new
#'   temporary directory for each call.
#' @param format Output image format. Default `"jpg"`.
#' @param prefix Filename prefix for extracted frames. Default `"keyframe"`.
#'
#' @return A `tl_frames` tibble of keyframes with `video_source` column.
#'
#' @details
#' With ffmpeg installed, only the I-frames are decoded, which is much faster
#' than reading the whole video. Otherwise [av::av_encode_video()] decodes
#' everything and keeps the I-frames. No shot detection is performed.
#'
#' @family video
#' @export
#' @examples
#' \dontrun{
#' keyframes <- video_extract_keyframes("film.mp4")
#' }
video_extract_keyframes <- function(video_path,
                                     output_dir = tempfile("tidylens_"),
                                     format = "jpg",
                                     prefix = "keyframe") {
  # Handle multiple videos
  if (length(video_path) > 1) {
    all_kf <- lapply(seq_along(video_path), function(i) {
      video_extract_keyframes(
        video_path[i],
        output_dir = output_dir,
        format = format,
        prefix = paste0(prefix, "_v", i)
      )
    })
    result <- dplyr::bind_rows(all_kf)
    class(result) <- c("tl_frames", class(result)[class(result) != "tl_frames"])
    return(result)
  }

  video_get_info(video_path)  # stops early if this is not a readable video

  cli::cli_alert_info("Extracting keyframes (I-frames) from {basename(video_path)}...")

  extracted <- write_keyframes(video_path, output_dir, prefix, format)
  if (length(extracted) == 0) {
    cli::cli_warn("No keyframes extracted from {basename(video_path)}.")
    return(load_frame_files(character(0)))
  }

  cli::cli_alert_success("Extracted {length(extracted)} keyframes")

  result <- load_frame_files(extracted, same_size = TRUE, pixel_aspect = pixel_aspect(video_path))
  result$video_source <- normalizePath(video_path, mustWork = FALSE)
  result
}
