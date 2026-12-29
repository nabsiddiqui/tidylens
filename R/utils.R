#' Internal utility functions for tidylens
#'
#' @keywords internal
#' @name utils
#' @noRd
NULL

tl_error <- function(message) {
  structure(list(message = message), class = "tl_error")
}

is_tl_error <- function(x) inherits(x, "tl_error")

# ---- pixel cache -----------------------------------------------------------
# Holds decoded, downsampled frames as raw arrays (4 bytes per pixel), so a
# whole film fits in memory and chained calls decode each file once.

.tl_cache <- new.env(parent = emptyenv())
.tl_cache$pixels <- new.env(parent = emptyenv())
.tl_cache$bytes <- 0

tl_cache_enabled <- function() {
  isTRUE(getOption("tidylens.cache", TRUE))
}

tl_cache_limit <- function() {
  mb <- suppressWarnings(as.numeric(getOption("tidylens.cache_mb", 512)))
  if (length(mb) != 1L || is.na(mb) || mb < 0) mb <- 512
  mb * 1024^2
}

tl_cache_keys <- function(paths, downsample) {
  info <- file.info(paths, extra_cols = FALSE)
  paste(normalizePath(paths, mustWork = FALSE), as.numeric(info$mtime),
        info$size, ds_key(downsample), sep = "|")
}

ds_key <- function(downsample) {
  if (is.null(downsample) || !is.numeric(downsample) || downsample <= 0) 0 else downsample
}

# Add decoded frames, dropping frames from earlier calls first when space runs
# out. Frames of the current call are never dropped to make room for each
# other: that would leave nothing useful behind after a long film.
tl_cache_store <- function(keys, arrays, in_use = keys) {
  limit <- tl_cache_limit()
  sizes <- lengths(arrays)
  if (.tl_cache$bytes + sum(sizes) > limit) {
    old <- setdiff(ls(.tl_cache$pixels, all.names = TRUE, sorted = FALSE), in_use)
    freed <- sum(vapply(old, function(k) length(.tl_cache$pixels[[k]]), numeric(1)))
    rm(list = old, envir = .tl_cache$pixels)
    .tl_cache$bytes <- .tl_cache$bytes - freed
  }
  fits <- .tl_cache$bytes + cumsum(sizes) <= limit
  for (i in which(fits)) assign(keys[i], arrays[[i]], envir = .tl_cache$pixels)
  .tl_cache$bytes <- .tl_cache$bytes + sum(sizes[fits])
  invisible(NULL)
}

#' Clear the tidylens pixel cache
#'
#' Tidylens keeps decoded and downsampled frames in memory so that chained
#' `frame_extract_*()` calls do not re-read the same image files. The cache is
#' limited to 512 MB, enough for several thousand frames; change that with
#' `options(tidylens.cache_mb = )`. Frames are keyed by path, modification
#' time, size, and downsample size, so edited files are re-read automatically.
#' Call this function to free memory immediately, or set
#' `options(tidylens.cache = FALSE)` to turn the cache off.
#'
#' @return `TRUE`, invisibly.
#' @export
clear_tidylens_cache <- function() {
  .tl_cache$pixels <- new.env(parent = emptyenv())
  .tl_cache$bytes <- 0
  invisible(TRUE)
}

# ---- pixel access ----------------------------------------------------------

# Decode one file to a raw H x W x 4 array: red, green, blue, gray (0-255).
decode_frame <- function(path, downsample = NULL) {
  img <- magick::image_read(path)
  side <- ds_key(downsample)
  if (side > 0) {
    info <- magick::image_info(img)
    if (max(info$width, info$height) > side) {
      # "200x200>" fits inside the box, keeps the aspect ratio, only shrinks.
      full <- img
      img <- magick::image_resize(full, sprintf("%dx%d>", as.integer(side), as.integer(side)))
      magick::image_destroy(full)
    }
  }
  gray_img <- magick::image_convert(img, colorspace = "gray")
  # Free now: R cannot see how much memory magick images hold.
  on.exit({
    magick::image_destroy(img)
    magick::image_destroy(gray_img)
  })
  rgb <- unclass(magick::image_data(img, channels = "rgb"))
  gray <- unclass(magick::image_data(gray_img))
  w <- dim(rgb)[2]
  h <- dim(rgb)[3]
  # magick stores channel x width x height.
  out <- c(aperm(rgb, c(3L, 2L, 1L)), t(matrix(gray[1L, , ], w, h)))
  dim(out) <- c(h, w, 4L)
  out
}

#' Pixel views of one frame
#'
#' Every view (channel, histogram, gradient, ...) is computed the first time it
#' is used and then shared, so features that need the same quantity do not
#' repeat the work.
#'
#' @param x H x W x 4 array (red, green, blue, gray), H x W x 3 array (RGB) or
#'   H x W matrix (gray), with values 0-255.
#' @return An environment. Channels are integer vectors in column-major order,
#'   `gray` is an integer matrix.
#'
#' @keywords internal
#' @noRd
as_px <- function(x) {
  if (is.environment(x)) return(x)
  d <- dim(x)
  nr <- d[1]
  nc <- d[2]
  n <- nr * nc
  px <- new.env(parent = emptyenv())
  here <- environment()
  view <- function(name, value) {
    eval(substitute(delayedAssign(name, value, eval.env = here, assign.env = px)))
  }
  plane <- function(k) as.integer(x[seq.int((k - 1) * n + 1, k * n)])
  gray_plane <- if (length(d) == 2L) 1L else 4L

  px$nr <- nr
  px$nc <- nc
  px$n <- n
  view("r", plane(1L))
  view("g", plane(2L))
  view("b", plane(3L))
  view("gray", matrix(plane(gray_plane), nr, nc))
  view("hist_r", tabulate(px$r + 1L, 256L))
  view("hist_g", tabulate(px$g + 1L, 256L))
  view("hist_b", tabulate(px$b + 1L, 256L))
  view("hist_gray", tabulate(px$gray + 1L, 256L))
  view("max_rgb", pmax.int(px$r, px$g, px$b))
  view("delta", px$max_rgb - pmin.int(px$r, px$g, px$b))
  # Squared and plain gradient magnitude on the 0-255 scale.
  view("grad2", {
    g <- grad_xy(px$gray)
    g$gx * g$gx + g$gy * g$gy
  })
  view("grad", sqrt(px$grad2))
  # Shannon entropy of the gray histogram, in bits.
  view("entropy", {
    p <- px$hist_gray / n
    p <- p[p > 0]
    -sum(p * log2(p))
  })
  px
}

# Forward-difference gradient of a matrix, with a zero first row/column.
grad_xy <- function(mat) {
  nr <- nrow(mat)
  nc <- ncol(mat)
  gx <- mat
  gx[, 1] <- 0L
  if (nc > 1) gx[, -1] <- mat[, -1] - mat[, -nc]
  gy <- mat
  gy[1, ] <- 0L
  if (nr > 1) gy[-1, ] <- mat[-1, ] - mat[-nr, ]
  list(gx = gx, gy = gy)
}

# Exact statistics of 0-255 integers from their 256-bin histogram.
# Levels are doubles because integer sums overflow on 4K frames.
gray_levels <- as.numeric(0:255)

hist_mean <- function(h) sum(h * gray_levels) / sum(h)

hist_sd <- function(h) {
  n <- sum(h)
  sqrt(sum(h * (gray_levels - hist_mean(h))^2) / (n - 1))
}

hist_median <- function(h) {
  n <- sum(h)
  cum <- cumsum(h)
  middle <- c((n + 1) %/% 2, n %/% 2 + 1)
  mean(findInterval(middle - 1, cum))
}

hist_range <- function(h) range(which(h > 0)) - 1

# ---- image mapping ---------------------------------------------------------

resolve_cores <- function(cores = NULL, n = 1L) {
  if (.Platform$OS.type != "unix" || n < 2L) return(1L)
  if (is.null(cores)) cores <- getOption("tidylens.cores", NULL)
  if (is.null(cores)) {
    if (n < 8L) return(1L)
    dc <- tryCatch(parallel::detectCores(logical = TRUE), error = function(e) NA)
    cores <- if (is.na(dc)) 1L else min(8L, dc - 1L)
  }
  cores <- suppressWarnings(as.integer(cores))
  if (length(cores) != 1L || is.na(cores) || cores < 1L) cores <- 1L
  min(cores, n)
}

#' Apply a function to the pixels of every frame
#'
#' Frames are decoded inside the worker processes, so reading runs in parallel
#' too. Decoded pixels are kept in the session cache for the next call.
#'
#' @param tl_frames A tl_frames tibble.
#' @param fn Function applied to each frame's pixel views, see `as_px()`.
#' @param downsample Optional maximum side length.
#' @param msg Progress bar message.
#' @param cores Number of worker processes. `NULL` uses
#'   `getOption("tidylens.cores")` or an automatic default.
#' @param keep Store decoded pixels in the cache?
#'
#' @return List of results, `NULL` for frames that failed.
#'
#' @keywords internal
#' @noRd
map_images <- function(tl_frames, fn, downsample = NULL, msg = "Processing images",
                       cores = NULL, keep = TRUE) {
  validate_tl_frames(tl_frames)

  n <- nrow(tl_frames)
  if (n == 0L) return(list())
  paths <- tl_frames$local_path
  cores <- resolve_cores(cores, n)

  # Full-size frames are never cached: a film's worth would exhaust memory.
  cached <- tl_cache_enabled() && ds_key(downsample) > 0
  keep <- keep && cached
  keys <- if (cached) tl_cache_keys(paths, downsample) else character(n)

  run_one <- function(i) {
    tryCatch({
      arr <- if (cached) .tl_cache$pixels[[keys[i]]]
      hit <- !is.null(arr)
      if (!hit) arr <- decode_frame(paths[i], downsample)
      list(value = fn(as_px(arr)), pixels = if (keep && !hit) arr)
    }, error = function(e) list(value = tl_error(conditionMessage(e))))
  }

  if (cores > 1L) {
    # Several small batches per worker keep fast and slow cores equally busy.
    batches <- parallel::splitIndices(n, min(n, cores * 4L))
    out <- parallel::mclapply(batches, function(ix) lapply(ix, run_one),
                              mc.cores = cores, mc.preschedule = FALSE)
    # A worker that was killed returns no list; redo its frames here.
    lost <- !vapply(out, is.list, logical(1))
    out[lost] <- lapply(batches[lost], function(ix) lapply(ix, run_one))
    out <- unlist(out, recursive = FALSE)
  } else {
    out <- vector("list", n)
    cli::cli_progress_bar(msg, total = n)
    for (i in seq_len(n)) {
      out[[i]] <- run_one(i)
      cli::cli_progress_update()
    }
    cli::cli_progress_done()
  }

  if (keep) {
    pixels <- lapply(out, `[[`, "pixels")
    fresh <- which(!vapply(pixels, is.null, logical(1)) & !duplicated(keys))
    if (length(fresh) > 0) tl_cache_store(keys[fresh], pixels[fresh], in_use = keys)
  }

  lapply(seq_len(n), function(i) {
    value <- out[[i]]$value
    if (!is_tl_error(value)) return(value)
    cli::cli_warn("Error processing {basename(paths[i])}: {value$message}")
    NULL
  })
}

# Compute features for every frame and add them as columns.
add_features <- function(tl_frames, fn, downsample, msg, cores = NULL, keep = TRUE) {
  bind_results(tl_frames, map_images(tl_frames, fn, downsample = downsample,
                                     msg = msg, cores = cores, keep = keep))
}

#' Bind per-image results onto a tl_frames tibble as columns
#'
#' Converts a list of named lists (one per image, possibly NULL on failure)
#' into typed columns appended to `tl_frames`. Column types are inferred
#' from the first non-NULL result: doubles stay doubles, integers stay
#' integers, characters stay characters. NULL/missing entries become the
#' appropriate NA for the column type.
#'
#' @param tl_frames A tl_frames tibble.
#' @param results List of named lists from `map_images()`.
#' @return `tl_frames` with result fields added as columns.
#'
#' @keywords internal
#' @noRd
bind_results <- function(tl_frames, results) {
  ok <- which(!vapply(results, is.null, logical(1)))
  if (length(ok) == 0) return(tl_frames)

  fields <- names(results[[ok[1]]])
  columns <- lapply(fields, function(field) {
    vals <- unlist(lapply(results[ok], `[[`, field), use.names = FALSE)
    # Every value missing (e.g. dominant_hue across a black-and-white film).
    if (all(is.na(vals))) vals <- as.numeric(vals)
    column <- rep(vals[NA_integer_], length(results))
    column[ok] <- vals
    column
  })
  tl_frames[fields] <- columns
  tl_frames
}
