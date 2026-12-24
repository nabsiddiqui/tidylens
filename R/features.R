#' Extract all frame features in one pass
#'
#' Compute every classical per-frame descriptor in tidylens with a single
#' decode per image. The column names and values match the individual
#' `frame_extract_*()` functions, so you can use this instead of piping a
#' dozen separate calls: each image is read, downsampled, and converted to
#' RGB/grayscale once, and its pixels are shared across all feature families.
#'
#' ## What it computes
#' Color and tone (`brightness*`, `mean_*`, `median_*`, `mode_*`,
#' `saturation_*`, `colourfulness`, `warmth`, `tint`, `dominant_color_*`,
#' `color_variance`, `color_range_*`, `cm_*`, `dominant_hue*`, `hue_entropy`,
#' `hue_concentration`), composition (`simplicity`, `symmetry_*`, `balance`,
#' `rule_of_thirds`, `visual_complexity`, `center_*`, `peripheral_brightness`),
#' texture (`glcm_*`, `sharpness`, `rms_contrast`, `michelson_contrast`), and
#' the uniform-LBP histogram (`lbp_*`). Set `include_color_hist = TRUE` to add
#' the `color_hist` list column.
#'
#' @param tl_frames A tl_frames tibble.
#' @param downsample Maximum side length for all analysis. Default 200.
#' @param mode_bins Number of bins per channel for `mode_*` features. Default 32.
#' @param hue_bins Number of hue histogram bins. Default 12.
#' @param glcm_levels Gray levels for the GLCM. Default 32.
#' @param glcm_dx,glcm_dy GLCM co-occurrence offsets. Defaults 1 and 0.
#' @param lbp_radius LBP neighbourhood radius. Default 1.
#' @param lbp_n_points LBP sampling points. Default 8.
#' @param lbp_bins Optional number of LBP histogram bins (`NULL` = full 59).
#' @param brightness_method `"mean"` or `"median"` for `brightness`.
#' @param center_ratio Size of the center region for center-bias features.
#'   Default 0.5.
#' @param include_color_hist Add the `color_hist` list column from
#'   [frame_extract_color_histogram()]? Default `FALSE`.
#' @param histogram_bins Bins per channel for `color_hist`. Default 16.
#' @param cores Worker processes (`NULL` = automatic).
#'
#' @return The input tibble with all feature columns added.
#'
#' @family color
#' @family texture
#' @family fluency
#' @export
#' @examples
#' \dontrun{
#' shots <- video_extract_shots("film.mp4")
#' shots <- frame_extract_all(shots)
#' }
frame_extract_all <- function(tl_frames,
                              downsample = 200,
                              mode_bins = 32,
                              hue_bins = 12,
                              glcm_levels = 32,
                              glcm_dx = 1,
                              glcm_dy = 0,
                              lbp_radius = 1,
                              lbp_n_points = 8,
                              lbp_bins = NULL,
                              brightness_method = "mean",
                              center_ratio = 0.5,
                              include_color_hist = FALSE,
                              histogram_bins = 16,
                              cores = NULL) {
  validate_tl_frames(tl_frames)

  results <- map_images(tl_frames, function(img) {
    rgb <- rgb_array(img)
    gray <- gray_matrix(img)
    out <- list()
    out <- c(out, compute_brightness(gray, method = brightness_method))
    out <- c(out, compute_color_mean(rgb))
    out <- c(out, compute_saturation(rgb))
    out <- c(out, compute_colourfulness(rgb))
    out <- c(out, compute_warmth(rgb))
    out <- c(out, compute_dominant_color(rgb))
    out <- c(out, compute_color_variance(rgb))
    out <- c(out, compute_color_median(rgb))
    out <- c(out, compute_color_mode(rgb, n_bins = mode_bins))
    out <- c(out, compute_hue_histogram(rgb, n_bins = hue_bins))
    out <- c(out, compute_color_moments(rgb))
    out <- c(out, compute_fluency(gray))
    out <- c(out, compute_rule_of_thirds(gray))
    out <- c(out, compute_visual_complexity(gray))
    out <- c(out, compute_center_bias(gray, center_ratio = center_ratio))
    out <- c(out, compute_glcm(gray, levels = glcm_levels, dx = glcm_dx, dy = glcm_dy))
    out <- c(out, compute_sharpness(gray))
    out <- c(out, compute_contrast(gray))
    out <- c(out, compute_lbp(gray, radius = lbp_radius,
                              n_points = lbp_n_points, bins = lbp_bins))
    out
  }, downsample = downsample, msg = "Extracting all frame features",
     cores = cores)

  out <- bind_results(tl_frames, results)
  if (isTRUE(include_color_hist)) {
    out <- frame_extract_color_histogram(out, bins = histogram_bins,
                                         downsample = downsample)
  }
  out
}
