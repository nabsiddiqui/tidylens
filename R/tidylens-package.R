#' tidylens: Classical Film-Frame Analysis in R
#'
#' A tidy, pipeable toolkit for classical film-frame analysis. Tidylens turns
#' video files into `tl_frames` tibbles, extracts inspectable visual features
#' and vector representations, and detects shots. Everything is formula-based
#' and runs locally, without CNNs, trained models, cloud APIs, or Python
#' workflows.
#'
#' @keywords internal
#'
#' @import magick
#' @import tibble
#' @importFrom rlang "%||%"
#' @importFrom dplyr bind_cols
#' @importFrom cli cli_alert_info cli_alert_success cli_abort cli_progress_bar cli_progress_update cli_progress_done
#' @importFrom tools file_path_sans_ext
#' @importFrom stats var sd median setNames
"_PACKAGE"