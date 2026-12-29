#' Frame Vector Representations
#'
#' Functions for computing frame vector representations.
#'
#' @name vector_representations
#' @keywords internal
NULL

# Three concatenated channel histograms, each summing to 1.
compute_color_hist <- function(px, bins = 16) {
  px <- as_px(px)
  bin <- floor(0:255 / (256 / bins)) + 1
  rebin <- function(h) vapply(seq_len(bins), function(b) sum(h[bin == b]), numeric(1))
  c(rebin(px$hist_r), rebin(px$hist_g), rebin(px$hist_b)) / px$n
}

add_color_hist <- function(tl_frames, hists, bins) {
  tl_frames$color_hist <- lapply(hists, function(x) x %||% rep(NA_real_, bins * 3))
  tl_frames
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
  hists <- map_images(tl_frames, function(px) compute_color_hist(px, bins = bins),
                      downsample = downsample, msg = "Computing color histograms")
  add_color_hist(tl_frames, hists, bins)
}
