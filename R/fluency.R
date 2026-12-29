#' Fluency and Aesthetic Metrics
#'
#' Functions for computing visual fluency and aesthetic metrics.
#'
#' @name fluency
#' @keywords internal
NULL

# ---- internal matrix-level computations ------------------------------------

compute_fluency <- function(px) {
  px <- as_px(px)
  mat <- px$gray
  nr <- px$nr; nc <- px$nc
  simplicity <- 1 - (px$entropy / 8)

  mid_c <- nc %/% 2
  if (mid_c > 0) {
    left <- mat[, 1:mid_c, drop = FALSE]
    right <- mat[, nc:(nc - mid_c + 1), drop = FALSE]
    symmetry_h <- 1 - mean(abs(left - right)) / 255
  } else {
    symmetry_h <- NA_real_
  }

  mid_r <- nr %/% 2
  if (mid_r > 0) {
    top <- mat[1:mid_r, , drop = FALSE]
    bottom <- mat[nr:(nr - mid_r + 1), , drop = FALSE]
    symmetry_v <- 1 - mean(abs(top - bottom)) / 255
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
    quadrant_var <- stats::var(c(q1, q2, q3, q4) / 255)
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

compute_rule_of_thirds <- function(px) {
  px <- as_px(px)
  nr <- px$nr; nc <- px$nc
  if (nr < 3 || nc < 3) return(list(rule_of_thirds = NA_real_))
  gm <- px$grad
  # Pixel i spans i - 1 to i, so its middle is at i - 0.5. The second line
  # mirrors the first.
  third_rows <- round(nr / 3 + 0.5)
  third_rows <- c(third_rows, nr + 1 - third_rows)
  third_cols <- round(nc / 3 + 0.5)
  third_cols <- c(third_cols, nc + 1 - third_cols)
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

compute_visual_complexity <- function(px) {
  px <- as_px(px)
  # An edge is a gradient above 0.1 on the 0-1 scale.
  edge_density <- if (px$nr >= 3 && px$nc >= 3) mean(px$grad2 > 25.5^2) else 0
  intensity_var <- hist_sd(px$hist_gray) / 255
  complexity <- (px$entropy / 8 + edge_density + min(intensity_var, 1)) / 3
  list(visual_complexity = complexity)
}

compute_center_bias <- function(px, center_ratio = 0.5) {
  px <- as_px(px)
  mat <- px$gray
  nr <- px$nr; nc <- px$nc
  margin_r <- round(nr * (1 - center_ratio) / 2)
  margin_c <- round(nc * (1 - center_ratio) / 2)
  r1 <- margin_r + 1; r2 <- max(r1, nr - margin_r)
  c1 <- margin_c + 1; c2 <- max(c1, nc - margin_c)

  center <- mat[r1:r2, c1:c2, drop = FALSE]
  n_center <- length(center)
  n_total <- length(mat)
  center_brightness <- mean(center) / 255
  peripheral_brightness <- if (n_total > n_center) {
    (hist_mean(px$hist_gray) * n_total - mean(center) * n_center) /
      (n_total - n_center) / 255
  } else {
    NA_real_
  }

  if (nr >= 3 && nc >= 3) {
    gm <- px$grad
    center_grad <- sum(gm[r1:r2, c1:c2, drop = FALSE])
    center_salience <- center_grad / n_center / 255
    peripheral_salience <- if (n_total > n_center) {
      (sum(gm) - center_grad) / (n_total - n_center) / 255
    } else {
      NA_real_
    }
    center_bias <- if (isTRUE(peripheral_salience > 0)) {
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
#' Simple measures of how easy an image is to take in. The ideas come from
#' processing-fluency research and the imagefluency package, but the formulas
#' are tidylens's own, so the values cannot be compared with imagefluency's.
#'
#' @param tl_frames A tl_frames tibble.
#' @param downsample Maximum side length for analysis. Default 200.
#'
#' @return The input tibble with added columns:
#'   - `simplicity`: 1 - (entropy of the gray histogram) / 8. 1 = one flat tone.
#'
#'   - `symmetry_h`: Left-right symmetry: 1 - the mean gray difference between
#'     the left half and the mirrored right half. 1 = perfect mirror image.
#'
#'   - `symmetry_v`: The same for the top and bottom halves.
#'
#'   - `balance`: 1 - 4 x the variance of the four quadrants' mean brightness,
#'     at least 0. 1 = equally bright quadrants.
#'
#' @family fluency
#' @export
frame_extract_fluency_metrics <- function(tl_frames, downsample = 200) {
  add_features(tl_frames, compute_fluency, downsample, "Extracting fluency metrics")
}

#' Compute rule of thirds adherence
#'
#' Measure how well the image follows the rule of thirds composition.
#'
#' @param tl_frames A tl_frames tibble.
#' @param downsample Maximum side length for analysis. Default 200.
#'
#' @return The input tibble with added column:
#'   - `rule_of_thirds`: Edge strength in the 5 x 5 pixels around the four
#'     points where the third lines cross, relative to the whole image. 0.5 =
#'     the same as the image average; 1 = at least twice the average.
#'
#' @family fluency
#' @export
frame_extract_rule_of_thirds <- function(tl_frames, downsample = 200) {
  add_features(tl_frames, compute_rule_of_thirds, downsample, "Computing rule of thirds")
}

#' Extract visual complexity
#'
#' The mean of three measures: gray-level entropy (divided by 8), the share of
#' pixels on an edge (gradient above 0.1), and the standard deviation of
#' brightness.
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
  add_features(tl_frames, compute_visual_complexity, downsample,
               "Extracting visual complexity")
}

#' Analyze center bias
#'
#' Measure how much visual activity is concentrated in the center of the image.
#' Center bias is common in film and photography compositions.
#'
#' @param tl_frames A tl_frames tibble.
#' @param center_ratio Width and height of the center region relative to the
#'   image. Default 0.5, which covers a quarter of the area.
#' @param downsample Maximum side length for analysis. Default 200.
#'
#' @return The input tibble with added columns:
#'   - `center_bias`: Mean gradient in the center divided by the mean gradient
#'     outside it (>1 = center-weighted). Can be extreme when the surroundings
#'     are almost flat, for example in a nearly black frame.
#'   - `center_brightness`: Mean brightness in center region.
#'   - `peripheral_brightness`: Mean brightness in peripheral region.
#'   - `center_salience`: Mean gradient in the center region.
#'
#' @family fluency
#' @export
frame_extract_center_bias <- function(tl_frames, center_ratio = 0.5, downsample = 200) {
  add_features(tl_frames, function(px) compute_center_bias(px, center_ratio = center_ratio),
               downsample, "Analyzing center bias")
}
