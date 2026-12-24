#' Fluency and Aesthetic Metrics
#'
#' Functions for computing visual fluency and aesthetic metrics.
#'
#' @name fluency
#' @keywords internal
NULL

# ---- internal matrix-level computations ------------------------------------

compute_fluency <- function(gray) {
  mat <- gray / 255.0
  nr <- nrow(mat); nc <- ncol(mat)

  int_vals <- pmin(255L, as.integer(round(mat * 255)))
  hist_counts <- tabulate(int_vals + 1L, nbins = 256L)
  probs <- hist_counts / sum(hist_counts)
  probs <- probs[probs > 0]
  entropy <- -sum(probs * log2(probs))
  simplicity <- 1 - (entropy / 8)

  mid_c <- nc %/% 2
  if (mid_c > 0) {
    left <- mat[, 1:mid_c, drop = FALSE]
    right <- mat[, nc:(nc - mid_c + 1), drop = FALSE]
    symmetry_h <- 1 - mean(abs(left - right))
  } else {
    symmetry_h <- NA_real_
  }

  mid_r <- nr %/% 2
  if (mid_r > 0) {
    top <- mat[1:mid_r, , drop = FALSE]
    bottom <- mat[nr:(nr - mid_r + 1), , drop = FALSE]
    symmetry_v <- 1 - mean(abs(top - bottom))
  } else {
    symmetry_v <- NA_real_
  }

  half_r <- nr %/% 2
  half_c <- nc %/% 2
  if (half_r > 0 && half_c > 0) {
    q1 <- mean(mat[1:half_r, 1:half_c, drop = FALSE])
    q2 <- mean(mat[1:half_r, (half_c + 1):nc, drop = FALSE])
    q3 <- mean(mat[(half_r + 1):nr, 1:half_c, drop = FALSE])
    q4 <- mean(mat[(half_r + 1):nr, (half_c + 1):nc, drop = FALSE])
    quadrant_var <- stats::var(c(q1, q2, q3, q4))
    balance <- 1 - min(quadrant_var * 4, 1)
  } else {
    balance <- NA_real_
  }

  list(
    simplicity = simplicity,
    symmetry_h = symmetry_h,
    symmetry_v = symmetry_v,
    balance = balance
  )
}

compute_rule_of_thirds <- function(gray) {
  mat <- gray
  nr <- nrow(mat); nc <- ncol(mat)
  if (nr < 3 || nc < 3) return(list(rule_of_thirds = NA_real_))
  gm <- grad_mag(mat)
  third_rows <- round(c(nr / 3, 2 * nr / 3))
  third_cols <- round(c(nc / 3, 2 * nc / 3))
  power_points <- list(
    c(third_rows[1], third_cols[1]),
    c(third_rows[1], third_cols[2]),
    c(third_rows[2], third_cols[1]),
    c(third_rows[2], third_cols[2])
  )
  # 5x5 window around each power point (half-width 2).
  half_window <- 2L
  power_strength <- 0
  for (pp in power_points) {
    r1 <- max(1, pp[1] - half_window)
    r2 <- min(nr, pp[1] + half_window)
    c1 <- max(1, pp[2] - half_window)
    c2 <- min(nc, pp[2] + half_window)
    power_strength <- power_strength + mean(gm[r1:r2, c1:c2])
  }
  power_strength <- power_strength / 4
  overall_strength <- mean(gm)
  score <- if (overall_strength > 0) {
    min(power_strength / overall_strength, 2) / 2
  } else {
    0.5
  }
  list(rule_of_thirds = score)
}

compute_visual_complexity <- function(gray) {
  mat <- gray / 255.0
  nr <- nrow(mat); nc <- ncol(mat)
  hist_counts <- tabulate(pmin(255L, as.integer(round(mat * 255))) + 1L, nbins = 256L)
  probs <- hist_counts / sum(hist_counts)
  probs <- probs[probs > 0]
  entropy <- -sum(probs * log2(probs)) / 8
  edge_density <- if (nr >= 3 && nc >= 3) mean(grad_mag(mat) > 0.1) else 0
  intensity_var <- stats::sd(mat)
  complexity <- (entropy + edge_density + min(intensity_var, 1)) / 3
  list(visual_complexity = complexity)
}

compute_center_bias <- function(gray, center_ratio = 0.5) {
  mat <- gray / 255.0
  nr <- nrow(mat); nc <- ncol(mat)
  margin_r <- round(nr * (1 - center_ratio) / 2)
  margin_c <- round(nc * (1 - center_ratio) / 2)
  r1 <- max(1, margin_r); r2 <- min(nr, nr - margin_r)
  c1 <- max(1, margin_c); c2 <- min(nc, nc - margin_c)

  center <- mat[r1:r2, c1:c2, drop = FALSE]
  n_center <- length(center)
  n_total <- length(mat)
  center_brightness <- mean(center)
  peripheral_brightness <- if (n_total > n_center) {
    (sum(mat) - sum(center)) / (n_total - n_center)
  } else {
    NaN
  }

  if (nr >= 3 && nc >= 3) {
    gm <- grad_mag(mat)
    center_salience <- mean(gm[r1:r2, c1:c2, drop = FALSE])
    peripheral_salience <- if (n_total > n_center) {
      (sum(gm) - sum(gm[r1:r2, c1:c2, drop = FALSE])) / (n_total - n_center)
    } else {
      NaN
    }
    center_bias <- if (peripheral_salience > 0) {
      center_salience / peripheral_salience
    } else {
      NA_real_
    }
  } else {
    center_salience <- NA_real_
    center_bias <- NA_real_
  }

  list(
    center_bias = center_bias,
    center_brightness = center_brightness,
    peripheral_brightness = peripheral_brightness,
    center_salience = center_salience
  )
}

# ---- exported feature extractors ------------------------------------------

#' Extract fluency metrics
#'
#' Compute processing fluency metrics based on imagefluency package methodology.
#'
#' @param tl_frames A tl_frames tibble.
#' @param downsample Maximum side length for analysis. Default 200.
#'
#' @return The input tibble with added columns:
#'   - `simplicity`: Image simplicity (lower entropy = simpler).
#'
#'   - `symmetry_h`: Horizontal symmetry score.
#'
#'   - `symmetry_v`: Vertical symmetry score.
#'
#'   - `balance`: Visual balance score.
#'
#' @family fluency
#' @export
frame_extract_fluency_metrics <- function(tl_frames, downsample = 200) {
  validate_tl_frames(tl_frames)
  results <- map_images(tl_frames, function(img) {
    compute_fluency(gray_matrix(img))
  }, downsample = downsample, msg = "Extracting fluency metrics")
  bind_results(tl_frames, results)
}

#' Compute rule of thirds adherence
#'
#' Measure how well the image follows the rule of thirds composition.
#'
#' @param tl_frames A tl_frames tibble.
#' @param downsample Maximum side length for analysis. Default 200.
#'
#' @return The input tibble with added column:
#'   - `rule_of_thirds`: Score indicating adherence to rule of thirds (0-1).
#'
#' @family fluency
#' @export
frame_extract_rule_of_thirds <- function(tl_frames, downsample = 200) {
  validate_tl_frames(tl_frames)
  results <- map_images(tl_frames, function(img) {
    compute_rule_of_thirds(gray_matrix(img))
  }, downsample = downsample, msg = "Computing rule of thirds")
  bind_results(tl_frames, results)
}

#' Extract visual complexity
#'
#' Compute visual complexity using multiple measures.
#'
#' @param tl_frames A tl_frames tibble.
#' @param downsample Maximum side length for analysis. Default 200.
#'
#' @return The input tibble with added column:
#'   - `visual_complexity`: Combined complexity score (0-1).
#'
#' @family fluency
#' @export
frame_extract_visual_complexity <- function(tl_frames, downsample = 200) {
  validate_tl_frames(tl_frames)
  results <- map_images(tl_frames, function(img) {
    compute_visual_complexity(gray_matrix(img))
  }, downsample = downsample, msg = "Extracting visual complexity")
  bind_results(tl_frames, results)
}

#' Analyze center bias
#'
#' Measure how much visual activity is concentrated in the center of the image.
#' Center bias is common in film and photography compositions.
#'
#' @param tl_frames A tl_frames tibble.
#' @param center_ratio Size of center region relative to image. Default 0.5 (central 50%).
#' @param downsample Maximum side length for analysis. Default 200.
#'
#' @return The input tibble with added columns:
#'   - `center_bias`: Ratio of center activity to peripheral activity (>1 = center-weighted).
#'   - `center_brightness`: Mean brightness in center region.
#'   - `peripheral_brightness`: Mean brightness in peripheral region.
#'   - `center_salience`: Center gradient magnitude vs peripheral.
#'
#' @family fluency
#' @export
frame_extract_center_bias <- function(tl_frames, center_ratio = 0.5, downsample = 200) {
  validate_tl_frames(tl_frames)
  results <- map_images(tl_frames, function(img) {
    compute_center_bias(gray_matrix(img), center_ratio = center_ratio)
  }, downsample = downsample, msg = "Analyzing center bias")
  bind_results(tl_frames, results)
}
