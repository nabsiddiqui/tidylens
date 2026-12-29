#' Color Analysis Functions
#'
#' Functions for extracting color metrics from images.
#'
#' @name color
#' @keywords internal
NULL

# ---- internal computations -------------------------------------------------
# Each takes pixel views (see `as_px()`) or a plain 0-255 pixel array, so the
# exported wrappers and frame_extract_all() share the same math.

hex_color <- function(r, g, b) grDevices::rgb(r, g, b)

compute_brightness <- function(px, method = "mean") {
  px <- as_px(px)
  b <- if (method == "median") hist_median(px$hist_gray) else hist_mean(px$hist_gray)
  list(brightness = b / 255, brightness_std = hist_sd(px$hist_gray) / 255)
}

compute_color_mean <- function(px) {
  px <- as_px(px)
  mean_r <- hist_mean(px$hist_r) / 255
  mean_g <- hist_mean(px$hist_g) / 255
  mean_b <- hist_mean(px$hist_b) / 255
  list(
    mean_r = mean_r,
    mean_g = mean_g,
    mean_b = mean_b,
    mean_hex = hex_color(mean_r, mean_g, mean_b)
  )
}

compute_saturation <- function(px) {
  px <- as_px(px)
  sat <- px$delta / px$max_rgb
  sat[px$max_rgb == 0L] <- 0
  list(
    saturation_mean = mean(sat),
    saturation_median = stats::median(sat),
    saturation_std = stats::sd(sat)
  )
}

compute_colourfulness <- function(px) {
  px <- as_px(px)
  rg <- px$r - px$g
  yb <- 0.5 * (px$r + px$g) - px$b
  spread <- sqrt(stats::var(rg) + stats::var(yb))
  list(colourfulness = spread + 0.3 * sqrt(mean(rg)^2 + mean(yb)^2))
}

compute_warmth <- function(px) {
  px <- as_px(px)
  mean_r <- hist_mean(px$hist_r)
  mean_g <- hist_mean(px$hist_g)
  mean_b <- hist_mean(px$hist_b)
  list(
    warmth = (mean_r - mean_b) / 255,
    tint = ((mean_r + mean_b) / 2 - mean_g) / 255
  )
}

# Group pixels into 8 x 8 x 8 RGB cells, take the fullest cell, and average the
# pixels inside it.
compute_dominant_color <- function(px) {
  px <- as_px(px)
  level <- 0:255 %/% 32L
  cell <- level[px$r + 1L] + (8L * level)[px$g + 1L] + (64L * level)[px$b + 1L] + 1L
  counts <- tabulate(cell, nbins = 512L)
  top <- which(cell == which.max(counts))
  dominant_rgb <- c(mean(px$r[top]), mean(px$g[top]), mean(px$b[top]))
  list(
    dominant_color_r = as.integer(round(dominant_rgb[1])),
    dominant_color_g = as.integer(round(dominant_rgb[2])),
    dominant_color_b = as.integer(round(dominant_rgb[3])),
    dominant_color_hex = hex_color(
      dominant_rgb[1] / 255, dominant_rgb[2] / 255, dominant_rgb[3] / 255
    ),
    dominant_color_proportion = max(counts) / px$n
  )
}

compute_color_variance <- function(px) {
  px <- as_px(px)
  hists <- list(px$hist_r, px$hist_g, px$hist_b)
  ranges <- vapply(hists, function(h) diff(hist_range(h)), numeric(1))
  list(
    color_variance = mean(vapply(hists, hist_sd, numeric(1))^2),
    color_range_r = ranges[1],
    color_range_g = ranges[2],
    color_range_b = ranges[3]
  )
}

compute_color_median <- function(px) {
  px <- as_px(px)
  med_r <- hist_median(px$hist_r) / 255
  med_g <- hist_median(px$hist_g) / 255
  med_b <- hist_median(px$hist_b) / 255
  list(
    median_r = med_r,
    median_g = med_g,
    median_b = med_b,
    median_hex = hex_color(med_r, med_g, med_b)
  )
}

compute_color_mode <- function(px, n_bins = 32) {
  px <- as_px(px)
  bin_size <- 256 / n_bins
  level <- floor(0:255 / bin_size)
  bin_id <- level[px$r + 1L] + (level * n_bins)[px$g + 1L] +
    (level * n_bins * n_bins)[px$b + 1L]
  freq_table <- tabulate(bin_id + 1)
  mode_idx <- which.max(freq_table)
  mode_bin <- mode_idx - 1L
  # Middle of the 0-255 values that fall in a bin.
  middle <- function(k) (mean(which(level == k)) - 1) / 255
  mode_r <- middle(mode_bin %% n_bins)
  mode_g <- middle(floor(mode_bin / n_bins) %% n_bins)
  mode_b <- middle(floor(mode_bin / (n_bins * n_bins)))
  list(
    mode_r = mode_r,
    mode_g = mode_g,
    mode_b = mode_b,
    mode_hex = hex_color(mode_r, mode_g, mode_b),
    mode_frequency = freq_table[mode_idx] / px$n
  )
}

compute_hue_histogram <- function(px, n_bins = 12) {
  px <- as_px(px)
  hue_names <- c("red", "orange", "yellow", "chartreuse", "green", "spring",
                 "cyan", "azure", "blue", "violet", "magenta", "rose")
  # Saturation > 0.1 and value > 0.1, compared as integers so that pixels
  # exactly on a cutoff don't drift by rounding error.
  valid <- which(px$delta * 10L > px$max_rgb & px$max_rgb > 25L)

  if (length(valid) < 10) {
    return(list(
      dominant_hue = NA_real_,
      dominant_hue_name = "gray",
      dominant_hue_proportion = NA_real_,
      hue_entropy = NA_real_,
      hue_concentration = NA_real_
    ))
  }

  hue <- hue_degrees(px$r[valid], px$g[valid], px$b[valid],
                     px$max_rgb[valid], px$delta[valid])
  bin_width <- 360 / n_bins
  hist_counts <- tabulate(pmin.int(floor(hue / bin_width) + 1, n_bins), nbins = n_bins)
  hist_probs <- hist_counts / sum(hist_counts)
  dominant_bin <- which.max(hist_counts)
  dominant_hue <- (dominant_bin - 0.5) * bin_width
  hue_name <- if (n_bins == 12) hue_names[dominant_bin] else paste0(round(dominant_hue), "deg")
  nonzero_probs <- hist_probs[hist_probs > 0]
  hue_entropy <- -sum(nonzero_probs * log2(nonzero_probs))
  list(
    dominant_hue = dominant_hue,
    dominant_hue_name = hue_name,
    dominant_hue_proportion = hist_probs[dominant_bin],
    hue_entropy = hue_entropy,
    hue_concentration = 1 - hue_entropy / log2(n_bins)
  )
}

# Hue in [0, 360) from integer channels. Gray pixels (delta 0) get hue 0.
hue_degrees <- function(r, g, b, max_rgb, delta) {
  is_r <- max_rgb == r
  is_g <- !is_r & max_rgb == g
  diff <- r - g
  diff[is_r] <- (g - b)[is_r]
  diff[is_g] <- (b - r)[is_g]
  offset <- 240 - 240 * is_r - 120 * is_g
  hue <- 60 * diff / pmax.int(delta, 1L) + offset
  negative <- which(hue < 0)
  hue[negative] <- hue[negative] + 360
  hue
}

compute_color_moments <- function(px) {
  px <- as_px(px)
  moments <- function(h) {
    m <- hist_mean(h)
    s <- hist_sd(h)
    skew <- if (s == 0) 0 else sum(h * (0:255 - m)^3) / ((sum(h) - 1) * s^3)
    c(m / 255, s / 255, skew)
  }
  stats::setNames(
    as.list(c(moments(px$hist_r), moments(px$hist_g), moments(px$hist_b))),
    paste0("cm_", rep(c("r", "g", "b"), each = 3), "_", c("mean", "std", "skew"))
  )
}

# ---- exported feature extractors ------------------------------------------

#' Extract brightness from images
#'
#' Compute overall image brightness (mean pixel intensity). Gray values are
#' Rec. 709 luma: 0.2127 R + 0.7152 G + 0.0722 B.
#'
#' @param tl_frames A tl_frames tibble.
#' @param downsample Maximum side length for analysis. Default 200.
#' @param method `"mean"` or `"median"`.
#'
#' @return The input tibble with added columns:
#'   - `brightness`: Mean/median brightness (0-1).
#'
#'   - `brightness_std`: Standard deviation of brightness.
#'
#' @family color
#' @export
#' @examples
#' \dontrun{
#' frames <- video_extract_frames_by_seconds("film.mp4", every = 5) |>
#'   frame_extract_brightness()
#' }
frame_extract_brightness <- function(tl_frames, downsample = 200, method = "mean") {
  add_features(tl_frames, function(px) compute_brightness(px, method = method),
               downsample, "Extracting brightness")
}

#' Extract mean color from images
#'
#' Compute per-image mean color in RGB color space.
#'
#' @param tl_frames A tl_frames tibble.
#' @param downsample Maximum side length for analysis. Default 200.
#'
#' @return The input tibble with added columns:
#'   - `mean_r`, `mean_g`, `mean_b`: Mean RGB values (0-1).
#'
#'   - `mean_hex`: Mean color as hex string.
#'
#' @family color
#' @export
frame_extract_color_mean <- function(tl_frames, downsample = 200) {
  add_features(tl_frames, compute_color_mean, downsample, "Extracting mean color")
}

#' Extract saturation from images
#'
#' Compute overall image saturation in HSV color space.
#'
#' @param tl_frames A tl_frames tibble.
#' @param downsample Maximum side length for analysis. Default 200.
#'
#' @return The input tibble with added columns:
#'   - `saturation_mean`: Mean saturation (0-1).
#'
#'   - `saturation_median`: Median saturation.
#'
#'   - `saturation_std`: Standard deviation.
#'
#' @family color
#' @export
frame_extract_saturation <- function(tl_frames, downsample = 200) {
  add_features(tl_frames, compute_saturation, downsample, "Extracting saturation")
}

#' Compute colourfulness (M3 metric)
#'
#' Compute the Hasler & Süsstrunk M3 colourfulness metric.
#'
#' @param tl_frames A tl_frames tibble.
#' @param downsample Maximum side length for analysis. Default 200.
#'
#' @return The input tibble with added column:
#'   - `colourfulness`: M3 metric value.
#'
#' @references
#' Hasler, D. and Süsstrunk, S. E. (2003). Measuring colorfulness in natural images.
#'
#' @family color
#' @export
frame_extract_colourfulness <- function(tl_frames, downsample = 200) {
  add_features(tl_frames, compute_colourfulness, downsample, "Computing colourfulness")
}

#' Extract color warmth/coolness
#'
#' Measure how warm (red/orange/yellow) or cool (blue/cyan) an image appears.
#'
#' @param tl_frames A tl_frames tibble.
#' @param downsample Maximum side length for analysis. Default 200.
#'
#' @return The input tibble with added columns:
#'   - `warmth`: Warmth score. Positive = warm (toward red/orange),
#'               Negative = cool (toward blue). Range approx -1 to 1.
#'
#'   - `tint`: Green-magenta tint. Positive = magenta, Negative = green.
#'             Range approx -1 to 1.
#'
#' @export
frame_extract_warmth <- function(tl_frames, downsample = 200) {
  add_features(tl_frames, compute_warmth, downsample, "Extracting warmth")
}

#' Extract dominant color
#'
#' Find the color that covers the most of an image. Pixels are grouped into
#' 512 broad color cells (8 levels per RGB channel); the result is the average
#' of the pixels in the fullest cell. For the average of the whole image use
#' [frame_extract_color_mean()].
#'
#' @param tl_frames A tl_frames tibble.
#' @param downsample Maximum side length for analysis. Default 200.
#'
#' @return The input tibble with added columns:
#'   - `dominant_color_hex`: Hex code of the dominant color.
#'   - `dominant_color_r/g/b`: RGB components (0-255).
#'   - `dominant_color_proportion`: Fraction of pixels in the dominant cell.
#'
#' @family color
#' @export
frame_extract_dominant_color <- function(tl_frames, downsample = 200) {
  add_features(tl_frames, compute_dominant_color, downsample, "Extracting dominant color")
}

#' Extract color variance
#'
#' Measure the variance/spread of colors in the image.
#'
#' @param tl_frames A tl_frames tibble.
#' @param downsample Maximum side length for analysis. Default 200.
#'
#' @return The input tibble with added columns:
#'   - `color_variance`: Overall color variance (higher = more varied colors).
#'   - `color_range_r/g/b`: Range (max - min) for each channel.
#'
#' @family color
#' @export
frame_extract_color_variance <- function(tl_frames, downsample = 200) {
  add_features(tl_frames, compute_color_variance, downsample, "Extracting color variance")
}

#' Extract median color
#'
#' Compute per-image median color in RGB.
#'
#' @param tl_frames A tl_frames tibble.
#' @param downsample Maximum side length for analysis. Default 200.
#'
#' @return The input tibble with added columns:
#'   - `median_r`, `median_g`, `median_b`: Median RGB values (0-1).
#'   - `median_hex`: Median color as hex string.
#'
#' @family color
#' @export
frame_extract_color_median <- function(tl_frames, downsample = 200) {
  add_features(tl_frames, compute_color_median, downsample, "Extracting median color")
}

#' Extract mode color
#'
#' Compute per-image mode (most frequent) color after binning.
#'
#' @param tl_frames A tl_frames tibble.
#' @param n_bins Number of bins per channel. Default 32.
#' @param downsample Maximum side length for analysis. Default 200.
#'
#' @return The input tibble with added columns:
#'   - `mode_r`, `mode_g`, `mode_b`: Mode RGB values (0-1).
#'   - `mode_hex`: Mode color as hex string.
#'   - `mode_frequency`: Proportion of pixels with this binned color.
#'
#' @family color
#' @export
frame_extract_color_mode <- function(tl_frames, n_bins = 32, downsample = 200) {
  add_features(tl_frames, function(px) compute_color_mode(px, n_bins = n_bins),
               downsample, "Extracting mode color")
}

#' Extract hue histogram from images
#'
#' Compute hue distribution and statistics from HSV color space.
#'
#' @param tl_frames A tl_frames tibble.
#' @param n_bins Number of hue bins. Default 12 (30-degree bins).
#' @param downsample Maximum side length for analysis. Default 200.
#'
#' @return The input tibble with added columns:
#'   - `dominant_hue`: Most frequent hue bin center (0-360 degrees).
#'   - `dominant_hue_name`: Color name for dominant hue.
#'   - `dominant_hue_proportion`: Share of the colored pixels in the dominant bin.
#'   - `hue_entropy`: Shannon entropy of hue distribution (higher = more varied).
#'   - `hue_concentration`: Opposite of entropy (higher = more uniform hue).
#'
#' @details
#' Only colored pixels count: saturation and value must both exceed 0.1. A frame
#' with fewer than 10 of them, such as a black-and-white one, is named `"gray"`
#' and gets `NA` in the other columns.
#'
#' Bins start at 0 degrees, so "red" covers 0-30 and "rose" covers 330-360.
#'
#' @family color
#' @export
frame_extract_hue_histogram <- function(tl_frames, n_bins = 12, downsample = 200) {
  add_features(tl_frames, function(px) compute_hue_histogram(px, n_bins = n_bins),
               downsample, "Extracting hue histogram")
}

#' Extract Color Moments
#'
#' @description
#' Computes statistical color moments for each image. Color moments are a
#' compact way to characterize color distributions, widely used in image
#' retrieval systems (CBIR).
#'
#' **What are Color Moments?**
#' Think of them like summary statistics for colors:
#' - **Mean**: The "average" color of each channel.
#' - **Standard deviation**: How spread out the colors are.
#' - **Skewness**: Whether colors lean toward dark or bright.
#'
#' @param tl_frames A tl_frames tibble.
#' @param downsample Maximum side length for analysis. Default 200.
#'
#' @return The input tibble with added columns:
#'   - `cm_r_mean`, `cm_r_std`, `cm_r_skew` (and same for g, b).
#'
#' @details
#' Color moments provide a more compact representation than full histograms.
#' The first three moments (mean, std, skewness) capture most of the
#' discriminative information for image retrieval tasks.
#'
#' Skewness interpretation:
#' - Negative skew: distribution leans toward higher values (brighter).
#' - Positive skew: distribution leans toward lower values (darker).
#' - Zero: symmetric distribution.
#'
#' @references
#' Stricker, M. & Orengo, M. (1995). Similarity of Color Images.
#' SPIE Storage and Retrieval for Image and Video Databases III.
#'
#' @family color
#' @export
frame_extract_color_moments <- function(tl_frames, downsample = 200) {
  add_features(tl_frames, compute_color_moments, downsample, "Extracting color moments")
}
