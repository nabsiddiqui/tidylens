#' Shot Scale Feature Extractors (Internal)
#'
#' Engineered features for classical shot-scale classification, following
#' Canini, Benini & Leonardi (2011) and Hou & Zhang (2007). All functions
#' operate on a single magick image and return a numeric vector. All are signal
#' processing and statistics except face coverage, which comes from
#' libfacedetection, a small pretrained CNN that runs locally.
#'
#' @name shot_scale_features
#' @keywords internal
#' @noRd
NULL

# Separable box-filter mean over an already reflection-padded matrix.
# `padded` has (nr + 2*pad) rows and (nc + 2*pad) cols; output[i, j] is the
# mean of the sz x sz window padded[i:(i + sz - 1), j:(j + sz - 1)].
box_mean_padded <- function(padded, nr, nc, sz) {
  cs <- rbind(0, apply(padded, 2, cumsum))
  vs <- cs[(seq_len(nr) + sz), , drop = FALSE] - cs[seq_len(nr), , drop = FALSE]
  cs2 <- cbind(0, t(apply(vs, 1, cumsum)))
  hs <- cs2[, (seq_len(nc) + sz), drop = FALSE] - cs2[, seq_len(nc), drop = FALSE]
  hs / (sz * sz)
}

# n x n matrix of Gaussian smoothing weights; each row sums to 1, so edges are
# renormalised rather than darkened.
gaussian_weights <- function(n, sigma = 2.5) {
  w <- exp(-outer(seq_len(n), seq_len(n), `-`)^2 / (2 * sigma^2))
  w / rowSums(w)
}

#' Spectral residual saliency map
#'
#' Computes a saliency map via the spectral residual method of Hou & Zhang
#' (CVPR 2007): 2-D FFT -> log amplitude -> subtract its 3x3 local average ->
#' inverse FFT of `exp(residual + i * phase)` -> squared magnitude -> Gaussian
#' smoothing (sigma = 2.5 px, as in the authors' code). The resulting saliency
#' map highlights figure-ground structure without any learned parameters.
#'
#' The method is scale-dependent: the authors use images 64 pixels wide, so
#' callers should resize to that width first.
#'
#' @param gray_mat A numeric matrix of grayscale values in 0..1, H x W.
#' @return A list with: `map` (H x W saliency matrix scaled to 0..1),
#'   `coverage` (fraction of pixels above mean + 1 sd), `centroid_x` and
#'   `centroid_y` (normalised to 0..1), `peak` (saliency of the strongest pixel
#'   as a multiple of the mean), and the bounding box of the salient pixels.
#'
#' @keywords internal
#' @noRd
spectral_residual_saliency <- function(gray_mat) {
  nr <- nrow(gray_mat); nc <- ncol(gray_mat)
  # Too small, or a flat frame with no structure to be salient.
  if (nr < 8 || nc < 8 || diff(range(gray_mat)) == 0) {
    return(list(map = matrix(0, nr, nc), coverage = 0,
                centroid_x = 0.5, centroid_y = 0.5, peak = 0,
                bbox_width = 0, bbox_height = 0, bbox_area = 0,
                bbox_aspect = 0))
  }

  # fft() on a matrix is the 2-D transform; keep the dims.
  spectrum <- stats::fft(gray_mat)
  log_amp <- log(Mod(spectrum) + 1e-8)
  # 3x3 local average of the log amplitude, repeating the edge values.
  padded <- log_amp[c(1L, seq_len(nr), nr), c(1L, seq_len(nc), nc)]
  residual <- log_amp - box_mean_padded(padded, nr, nc, 3L)
  S <- Mod(stats::fft(exp(residual + 1i * Arg(spectrum)), inverse = TRUE))^2
  S <- gaussian_weights(nr) %*% S %*% t(gaussian_weights(nc))
  peak <- max(S) / mean(S)
  S <- (S - min(S)) / (diff(range(S)) + 1e-300)

  threshold <- mean(S) + stats::sd(S)
  salient <- S > threshold
  coverage <- mean(salient)
  total_salience <- sum(S)
  if (coverage > 1e-8 && total_salience > 0) {
    row_mass <- rowSums(S)
    col_mass <- colSums(S)
    centroid_y <- sum(seq_len(nr) * row_mass) / total_salience / nr
    centroid_x <- sum(seq_len(nc) * col_mass) / total_salience / nc
    idx <- which(salient, arr.ind = TRUE)
    rows <- idx[, 1]; cols <- idx[, 2]
    bbox_height <- (max(rows) - min(rows) + 1L) / nr
    bbox_width <- (max(cols) - min(cols) + 1L) / nc
    bbox_area <- bbox_width * bbox_height
    bbox_aspect <- bbox_width / (bbox_height + 1e-8)
  } else {
    centroid_y <- 0.5; centroid_x <- 0.5
    bbox_width <- 0; bbox_height <- 0; bbox_area <- 0; bbox_aspect <- 0
  }
  list(map = S, coverage = coverage,
       centroid_x = centroid_x, centroid_y = centroid_y, peak = peak,
       bbox_width = bbox_width, bbox_height = bbox_height,
       bbox_area = bbox_area, bbox_aspect = bbox_aspect)
}

#' Face coverage ratio from face detection
#'
#' Wraps image.libfacedetection (a small pretrained CNN) to compute
#' the largest detected face bounding-box area as a fraction of frame area.
#'
#' @param img A magick image object.
#' @param info Image info list from `magick::image_info()`.
#' @return Numeric scalar in 0..1, or 0 if no face is detected or the
#'   package is unavailable.
#'
#' @keywords internal
#' @noRd
face_coverage_ratio <- function(img, info) {
  if (!requireNamespace("image.libfacedetection", quietly = TRUE)) {
    return(c(face_coverage = 0, n_faces = 0, face_y_center = 0.5))
  }
  tryCatch({
    # Downsample to ~300px for face detection speed
    max_side <- 300L
    if (max(info$height, info$width) > max_side) {
      img <- magick::image_resize(img, sprintf("%dx%d>", max_side, max_side))
      info <- magick::image_info(img)
    }
    faces <- image.libfacedetection::image_detect_faces(img)
    if (nrow(faces$detections) > 0) {
      frame_area <- info$width * info$height
      areas <- faces$detections$width * faces$detections$height
      max_idx <- which.max(areas)
      face_cov <- areas[max_idx] / frame_area
      face_y <- (faces$detections$y[max_idx] + faces$detections$height[max_idx] / 2) / info$height
      c(face_coverage = face_cov,
        n_faces = nrow(faces$detections),
        face_y_center = face_y)
    } else {
      c(face_coverage = 0, n_faces = 0, face_y_center = 0.5)
    }
  }, error = function(e) c(face_coverage = 0, n_faces = 0, face_y_center = 0.5))
}

#' Geometric and texture features for shot scale
#'
#' Combines saliency-derived geometric cues with spatial texture features
#' from the grayscale image. Returns a named numeric vector.
#'
#' @param img A magick image object.
#' @return A named numeric vector of features.
#'
#' @keywords internal
#' @noRd
geometric_features <- function(img) {
  info <- magick::image_info(img)
  w <- info$width; h <- info$height

  # Downsample to max ~128px for speed. Texture/saliency summary
  # features don't need full resolution.
  max_side <- 128L
  if (max(h, w) > max_side) {
    img <- magick::image_resize(img, sprintf("%dx%d>", max_side, max_side))
    info <- magick::image_info(img)
    w <- info$width; h <- info$height
  }

  gray_img <- magick::image_convert(img, colorspace = "gray")
  gray_data <- as.integer(magick::image_data(gray_img))
  mat <- if (length(dim(gray_data)) == 3) gray_data[, , 1] / 255 else gray_data / 255
  nr <- nrow(mat); nc <- ncol(mat)
  if (nr < 10 || nc < 10) {
    return(c(salience_coverage = 0, salience_centroid_x = 0.5,
             salience_centroid_y = 0.5, salience_peak = 0,
             salience_bbox_width = 0, salience_bbox_height = 0,
             salience_bbox_area = 0, salience_bbox_aspect = 0,
             upper_mass_ratio = 0.5, center_periphery_ratio = 1,
             laplacian_variance = 0, edge_density = 0,
             spatial_detail = 0, spatial_cv = 0))
  }

  # Hou & Zhang work at 64 pixels wide.
  sal <- spectral_residual_saliency(
    gray_matrix(magick::image_resize(gray_img, "64x")) / 255
  )
  sal_map <- sal$map
  sal_nr <- nrow(sal_map)
  upper_half <- sal_map[1:(sal_nr %/% 2), , drop = FALSE]
  upper_mass_ratio <- sum(upper_half) / (sum(sal_map) + 1e-8)

  gx <- abs(mat[, -1, drop = FALSE] - mat[, -nc, drop = FALSE])
  gy <- abs(mat[-1, , drop = FALSE] - mat[-nr, , drop = FALSE])
  min_r <- min(nrow(gx), nrow(gy)); min_c <- min(ncol(gx), ncol(gy))
  edge_mag <- gx[seq_len(min_r), seq_len(min_c), drop = FALSE] +
    gy[seq_len(min_r), seq_len(min_c), drop = FALSE]
  cr1 <- max(1L, round(min_r * 0.25)); cr2 <- min(min_r, round(min_r * 0.75))
  cc1 <- max(1L, round(min_c * 0.25)); cc2 <- min(min_c, round(min_c * 0.75))
  center_block <- edge_mag[cr1:cr2, cc1:cc2, drop = FALSE]
  center_energy <- mean(center_block)
  n_periph <- length(edge_mag) - length(center_block)
  periph_energy <- if (n_periph > 0)
    (sum(edge_mag) - sum(center_block)) / n_periph else center_energy
  center_periphery_ratio <- if (periph_energy > 1e-8) center_energy / periph_energy else 1

  lap <- mat[2:(nr - 1), 2:(nc - 1)] * (-4) +
         mat[1:(nr - 2), 2:(nc - 1)] + mat[3:nr, 2:(nc - 1)] +
         mat[2:(nr - 1), 1:(nc - 2)] + mat[2:(nr - 1), 3:nc]
  laplacian_variance <- stats::var(as.vector(lap))

  edge_threshold_val <- mean(edge_mag) + stats::sd(edge_mag)
  edge_density <- sum(edge_mag > edge_threshold_val) / length(edge_mag)

  block_size <- max(4L, min(nr, nc) %/% 8L)
  n_br <- nr %/% block_size; n_bc <- nc %/% block_size
  if (n_br > 0 && n_bc > 0) {
    block_vars <- numeric(n_br * n_bc); k <- 1L
    for (bi in seq_len(n_br)) for (bj in seq_len(n_bc)) {
      ri <- ((bi - 1L) * block_size + 1L):(bi * block_size)
      ci <- ((bj - 1L) * block_size + 1L):(bj * block_size)
      block_vars[k] <- stats::var(as.vector(mat[ri, ci])); k <- k + 1L
    }
    spatial_detail <- mean(block_vars, na.rm = TRUE)
    bv_mean <- spatial_detail
    spatial_cv <- if (bv_mean > 1e-8) stats::sd(block_vars, na.rm = TRUE) / bv_mean else 1
  } else {
    spatial_detail <- stats::var(as.vector(mat)); spatial_cv <- 1
  }

  c(salience_coverage = sal$coverage,
    salience_centroid_x = sal$centroid_x,
    salience_centroid_y = sal$centroid_y,
    salience_peak = sal$peak,
    salience_bbox_width = sal$bbox_width,
    salience_bbox_height = sal$bbox_height,
    salience_bbox_area = sal$bbox_area,
    salience_bbox_aspect = sal$bbox_aspect,
    upper_mass_ratio = upper_mass_ratio,
    center_periphery_ratio = center_periphery_ratio,
    laplacian_variance = laplacian_variance,
    edge_density = edge_density,
    spatial_detail = spatial_detail,
    spatial_cv = spatial_cv)
}

#' Color entropy of an image
#'
#' Shannon entropy of a 16-bin-per-channel concatenated RGB histogram.
#'
#' @param img A magick image object.
#' @return Numeric scalar (entropy in bits).
#'
#' @keywords internal
#' @noRd
color_entropy <- function(img) {
  tryCatch({
    rgb_data <- rgb_array(img)
    r_hist <- tabulate(as.integer(rgb_data[, , 1] / 255 * 15) + 1L, nbins = 16L)
    g_hist <- tabulate(as.integer(rgb_data[, , 2] / 255 * 15) + 1L, nbins = 16L)
    b_hist <- tabulate(as.integer(rgb_data[, , 3] / 255 * 15) + 1L, nbins = 16L)
    combined <- c(r_hist, g_hist, b_hist)
    p <- combined / sum(combined); p <- p[p > 0]
    -sum(p * log2(p))
  }, error = function(e) NA_real_)
}

#' Extract the full shot-scale feature vector for one image
#'
#' Combines all engineered features into a single named numeric vector
#' suitable for feeding to a trained Random Forest classifier.
#'
#' @param img A magick image object.
#' @param info Image info list from `magick::image_info()`.
#' @return A named numeric vector of shot-scale features.
#'
#' @keywords internal
#' @noRd
extract_shot_scale_features <- function(img, info = NULL) {
  if (is.null(info)) info <- magick::image_info(img)
  geo <- geometric_features(img)
  face_feats <- face_coverage_ratio(img, info)
  cent <- color_entropy(img)
  laplacian_per_edge <- geo["laplacian_variance"] / (geo["edge_density"] + 1e-8)

  c(geo,
    face_coverage = unname(face_feats["face_coverage"]),
    n_faces = unname(face_feats["n_faces"]),
    face_y_center = unname(face_feats["face_y_center"]),
    color_entropy = cent,
    laplacian_per_edge = unname(laplacian_per_edge))
}
