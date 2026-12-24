#' Frame Vector Representations
#'
#' Functions for computing frame vector representations.
#'
#' @name vector_representations
#' @keywords internal
NULL

compute_color_hist <- function(rgb, bins = 16) {
  bin_width <- 256 / bins
  r_bin <- floor(rgb[, , 1] / bin_width)
  g_bin <- floor(rgb[, , 2] / bin_width)
  b_bin <- floor(rgb[, , 3] / bin_width)
  r_hist <- tabulate(r_bin + 1, nbins = bins)
  g_hist <- tabulate(g_bin + 1, nbins = bins)
  b_hist <- tabulate(b_bin + 1, nbins = bins)
  total <- length(rgb[, , 1])
  c(r_hist, g_hist, b_hist) / total
}

#' Extract color histogram vector representation
#'
#' A lightweight no-CNN vector representation using color histograms.
#' Color histograms capture the distribution of colors in a frame and can
#' be used for simple similarity comparisons or as features for clustering.
#'
#' @param tl_frames A tl_frames tibble.
#' @param bins Number of bins per channel. Default 16.
#' @param downsample Maximum side length for analysis. Default 100.
#'
#' @return The input tibble with added column:
#'   - `color_hist`: List column with color histogram vectors (length = bins * 3).
#'
#' @family vector_representations
#' @export
frame_extract_color_histogram <- function(tl_frames, bins = 16, downsample = 100) {
  validate_tl_frames(tl_frames)
  results <- map_images(tl_frames, function(img) {
    list(color_hist = compute_color_hist(rgb_array(img), bins = bins))
  }, downsample = downsample, msg = "Computing color histograms")

  tl_frames$color_hist <- purrr::map(results, function(x) {
    if (is.null(x)) rep(NA_real_, bins * 3) else x$color_hist
  })
  tl_frames
}
