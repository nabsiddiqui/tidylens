#' Internal utility functions for tidylens
#'
#' @keywords internal
#' @name utils
#' @noRd
NULL

# ---- decoded-image cache ---------------------------------------------------

.tl_cache <- new.env(parent = emptyenv())
.tl_cache$store <- new.env(parent = emptyenv())
.tl_cache$keys <- character(0)
.tl_cache$pixels <- new.env(parent = emptyenv())
.tl_cache$pixel_keys <- character(0)

tl_error <- function(message) {
  structure(list(message = message), class = "tl_error")
}

is_tl_error <- function(x) inherits(x, "tl_error")

tl_cache_enabled <- function() {
  isTRUE(getOption("tidylens.cache", TRUE))
}

tl_cache_max <- function() {
  n <- suppressWarnings(as.integer(getOption("tidylens.cache_size", 256L)))
  if (is.na(n) || n < 1L) 256L else n
}

tl_cache_key <- function(path, downsample) {
  info <- file.info(path)
  paste(normalizePath(path, mustWork = FALSE),
        info$mtime, info$size, ds_key(downsample), sep = "|")
}

ds_key <- function(downsample) {
  if (is.null(downsample) || !is.numeric(downsample) || downsample <= 0) 0 else downsample
}

#' Clear the tidylens decoded-image cache
#'
#' Tidylens caches decoded and downsampled frames in memory so that chained
#' `frame_extract_*()` calls do not re-read the same image files. The cache is
#' bounded (default 256 images) and keyed by path, modification time, size, and
#' downsample size, so edited files are re-read automatically. Call this
#' function to free memory immediately; setting
#' `options(tidylens.cache = FALSE)` disables the cache entirely.
#'
#' @return `TRUE`, invisibly.
#' @export
clear_tidylens_cache <- function() {
  rm(list = ls(.tl_cache$store, all.names = TRUE), envir = .tl_cache$store)
  rm(list = ls(.tl_cache$pixels, all.names = TRUE), envir = .tl_cache$pixels)
  .tl_cache$keys <- character(0)
  .tl_cache$pixel_keys <- character(0)
  invisible(TRUE)
}

#' Downsample an image for analysis
#'
#' @param img A magick image object.
#' @param max_side Maximum side length in pixels.
#'
#' @return Downsampled magick image.
#'
#' @keywords internal
#' @noRd
downsample_image <- function(img, max_side = 200) {
  info <- magick::image_info(img)
  if (max(info$width, info$height) <= max_side) {
    return(img)
  }
  # "200x200>" scales to fit inside the box preserving aspect ratio and only
  # shrinks. One ImageMagick call instead of image_info + resize arithmetic.
  magick::image_resize(img, sprintf("%dx%d>", max_side, max_side))
}

#' Read and optionally downsample an image, with caching
#'
#' @keywords internal
#' @noRd
read_frame_image <- function(path, downsample = NULL) {
  img <- magick::image_read(path)
  if (!is.null(downsample) && is.numeric(downsample) && downsample > 0) {
    img <- downsample_image(img, downsample)
  }
  img
}

cached_frame_image <- function(path, downsample = NULL) {
  read_it <- function() {
    img <- read_frame_image(path, downsample)
    attr(img, "tl_key") <- tl_cache_key(path, downsample)
    attr(img, "tl_downsample") <- ds_key(downsample)
    img
  }
  # Full-resolution frames are never cached: a film's worth would exhaust memory.
  if (!tl_cache_enabled() || ds_key(downsample) == 0) {
    return(read_it())
  }
  key <- tl_cache_key(path, downsample)
  if (exists(key, envir = .tl_cache$store, inherits = FALSE)) {
    return(get(key, envir = .tl_cache$store, inherits = FALSE))
  }
  img <- read_it()
  assign(key, img, envir = .tl_cache$store)
  keys <- c(.tl_cache$keys, key)
  max_n <- tl_cache_max()
  if (length(keys) > max_n) {
    drop <- keys[seq_len(length(keys) - max_n)]
    rm(list = drop, envir = .tl_cache$store)
    keys <- keys[-seq_len(length(drop))]
  }
  .tl_cache$keys <- keys
  img
}

pixel_cache_get <- function(mode, img) {
  key <- attr(img, "tl_key", exact = TRUE)
  if (is.null(key) || !tl_cache_enabled()) return(NULL)
  pkey <- paste0(mode, "|", key)
  if (exists(pkey, envir = .tl_cache$pixels, inherits = FALSE)) {
    return(get(pkey, envir = .tl_cache$pixels, inherits = FALSE))
  }
  NULL
}

pixel_cache_set <- function(mode, img, value) {
  key <- attr(img, "tl_key", exact = TRUE)
  if (is.null(key) || !tl_cache_enabled()) return(invisible(value))
  pkey <- paste0(mode, "|", key)
  assign(pkey, value, envir = .tl_cache$pixels)
  keys <- c(.tl_cache$pixel_keys, pkey)
  max_n <- tl_cache_max()
  if (length(keys) > max_n) {
    drop <- keys[seq_len(length(keys) - max_n)]
    rm(list = drop, envir = .tl_cache$pixels)
    keys <- keys[-seq_len(length(drop))]
  }
  .tl_cache$pixel_keys <- keys
  invisible(value)
}

# ---- pixel access helpers --------------------------------------------------

#' RGB pixel array (integer 0-255, H x W x 3)
#' @keywords internal
#' @noRd
rgb_array <- function(img) {
  cached <- pixel_cache_get("rgb", img)
  if (!is.null(cached)) return(cached)
  arr <- as.integer(magick::image_data(img, channels = "rgb"))
  # Cache RGB pixel arrays for the analysis resolutions used by feature
  # chains; large 400px arrays are left uncached to bound memory use.
  ds <- attr(img, "tl_downsample", exact = TRUE)
  if (!is.null(ds) && ds <= 300) pixel_cache_set("rgb", img, arr)
  arr
}

#' Grayscale pixel matrix (integer 0-255, H x W)
#' @keywords internal
#' @noRd
gray_matrix <- function(img) {
  cached <- pixel_cache_get("gray", img)
  if (!is.null(cached)) return(cached)
  gray <- magick::image_convert(img, colorspace = "gray")
  data <- as.integer(magick::image_data(gray))
  if (length(dim(data)) == 3) data <- data[, , 1]
  pixel_cache_set("gray", img, data)
  data
}

#' Gradient components of a grayscale matrix
#'
#' Finite-difference Sobel-free gradient (forward difference, zero border).
#' Returns both components so callers that need edge direction (e.g. texture
#' features) don't have to recompute them. `grad_mag()` below derives
#' magnitude from the same components.
#'
#' @param mat Numeric/integer matrix (grayscale).
#' @return List with `gx` and `gy`, each same dims as `mat`.
#'
#' @keywords internal
#' @noRd
grad_xy <- function(mat) {
  nr <- nrow(mat); nc <- ncol(mat)
  gx <- mat
  if (nc > 1) {
    gx[, -1] <- mat[, -1] - mat[, -nc]
    gx[, 1] <- 0
  }
  gy <- mat
  if (nr > 1) {
    gy[-1, ] <- mat[-1, ] - mat[-nr, ]
    gy[1, ] <- 0
  }
  list(gx = gx, gy = gy)
}

#' Gradient magnitude of a grayscale matrix
#'
#' Thin wrapper over `grad_xy()` returning just the magnitude.
#'
#' @param mat Numeric/integer matrix (grayscale).
#' @return Numeric matrix of gradient magnitudes (same dims as `mat`).
#'
#' @keywords internal
#' @noRd
grad_mag <- function(mat) {
  g <- grad_xy(mat)
  gm <- sqrt(as.numeric(g$gx)^2 + as.numeric(g$gy)^2)
  dim(gm) <- c(nrow(mat), ncol(mat))
  gm
}

# ---- image mapping ---------------------------------------------------------

resolve_cores <- function(cores = NULL, n = 1L) {
  if (is.null(cores)) cores <- getOption("tidylens.cores", NULL)
  if (is.null(cores)) {
    if (.Platform$OS.type == "unix" && n >= 8L) {
      dc <- tryCatch(parallel::detectCores(logical = TRUE), error = function(e) 1L)
      cores <- min(4L, max(1L, as.integer(dc) - 1L))
    } else {
      cores <- 1L
    }
  }
  cores <- suppressWarnings(as.integer(cores))
  if (length(cores) != 1L || is.na(cores) || cores < 1L) cores <- 1L
  cores
}

#' Apply a function over images with progress
#'
#' Decoded images are pulled through the session cache so chained feature
#' calls read each file once. When more than one core is available (option
#' `tidylens.cores`, or automatically for 8+ frames on Unix) frames are
#' processed in parallel with forked workers.
#'
#' @param tl_frames A tl_frames tibble.
#' @param fn Function to apply to each image.
#' @param downsample Optional downsampling.
#' @param msg Progress bar message.
#' @param cores Number of worker processes. `NULL` uses
#'   `getOption("tidylens.cores")` or a conservative automatic default.
#'
#' @return List of results.
#'
#' @keywords internal
#' @noRd
map_images <- function(tl_frames, fn, downsample = NULL, msg = "Processing images",
                       cores = NULL) {
  validate_tl_frames(tl_frames)

  n <- nrow(tl_frames)
  if (n == 0L) return(list())
  paths <- tl_frames$local_path
  cores <- resolve_cores(cores, n)
  if (n < 2L) cores <- 1L

  load_one <- function(i) {
    tryCatch(
      cached_frame_image(paths[i], downsample),
      error = function(e) tl_error(conditionMessage(e))
    )
  }

  # Downsampled frames are loaded (or fetched from cache) sequentially so forked
  # workers inherit the cached magick objects instead of re-decoding the file.
  # Full-resolution frames are loaded one at a time and freed after use.
  full_res <- ds_key(downsample) == 0
  imgs <- if (full_res) NULL else lapply(seq_len(n), load_one)

  run_one <- function(i) {
    img <- if (full_res) load_one(i) else imgs[[i]]
    if (is_tl_error(img)) return(img)
    if (full_res) on.exit(magick::image_destroy(img), add = TRUE)
    tryCatch(fn(img), error = function(e) tl_error(conditionMessage(e)))
  }

  if (cores > 1L && .Platform$OS.type == "unix") {
    results <- parallel::mclapply(seq_len(n), run_one, mc.cores = cores)
  } else {
    results <- vector("list", n)
    cli::cli_progress_bar(msg, total = n)
    for (i in seq_len(n)) {
      results[[i]] <- run_one(i)
      cli::cli_progress_update()
    }
    cli::cli_progress_done()
  }

  for (i in seq_len(n)) {
    if (is_tl_error(results[[i]])) {
      cli::cli_warn("Error processing {basename(paths[i])}: {results[[i]]$message}")
      # `[[<-` with NULL would delete the slot and shift every later frame.
      results[i] <- list(NULL)
    }
  }

  results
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
  non_null <- purrr::discard(results, is.null)
  if (length(non_null) == 0) return(tl_frames)
  first <- non_null[[1]]

  for (field in names(first)) {
    vals <- lapply(results, function(x) {
      if (is.null(x)) return(NA) else x[[field]]
    })
    tl_frames[[field]] <- coerce_column(vals)
  }

  tl_frames
}

coerce_column <- function(vals) {
  non_na <- purrr::discard(vals, function(v) length(v) == 0 || (length(v) == 1 && is.na(v)))
  # Every value missing (e.g. dominant_hue across a black-and-white film).
  if (length(non_na) == 0) return(rep(NA_real_, length(vals)))
  template <- non_na[[1]]
  if (is.integer(template)) return(vapply(vals, function(v) if (is.null(v) || is.na(v)) NA_integer_ else as.integer(v), integer(1)))
  if (is.character(template)) return(vapply(vals, function(v) if (is.null(v) || is.na(v)) NA_character_ else as.character(v), character(1)))
  vapply(vals, function(v) if (is.null(v) || is.na(v)) NA_real_ else as.numeric(v), numeric(1))
}
