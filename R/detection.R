#' Detection Functions
#'
#' Functions for detecting faces and objects in images.
#'
#' @name detection
#' @keywords internal
NULL

#' Detect faces in images
#'
#' Detect faces using the image.libfacedetection package, a small pretrained
#' CNN that runs locally.
#'
#' @param tl_frames A tl_frames tibble.
#' @param min_size Minimum face size in pixels. Default 20.
#'
#' @return The input tibble with added columns:
#'   - `n_faces`: Number of faces detected.
#'
#'   - `faces`: List column with face bounding boxes (x, y, w, h, confidence).
#'
#'   - `face_area_prop`: Total face area as proportion of image.
#'
#' @family detection
#' @export
frame_detect_faces <- function(tl_frames, min_size = 20) {
  validate_tl_frames(tl_frames)

  if (!requireNamespace("image.libfacedetection", quietly = TRUE)) {
    cli::cli_abort("Package {.pkg image.libfacedetection} is required. Install with: install.packages('image.libfacedetection', repos = 'https://bnosac.r-universe.dev')")
  }

  n <- nrow(tl_frames)
  results <- map_images(tl_frames, function(img) {
    info <- magick::image_info(img)
    result <- image.libfacedetection::image_detect_faces(img)
    dets <- result$detections
    if (nrow(dets) > 0) {
      dets <- dets[dets$width >= min_size & dets$height >= min_size, , drop = FALSE]
    }
    if (nrow(dets) > 0) {
      img_area <- info$width[1] * info$height[1]
      list(n_faces = as.integer(nrow(dets)),
           faces = dets,
           face_area_prop = sum(dets$width * dets$height) / img_area)
    } else {
      list(n_faces = 0L, faces = data.frame(), face_area_prop = 0)
    }
  }, msg = "Detecting faces")

  n_faces <- rep(NA_integer_, n)
  faces <- vector("list", n)
  face_area_prop <- rep(NA_real_, n)
  for (i in seq_len(n)) {
    r <- results[[i]]
    if (is.null(r)) {
      faces[[i]] <- data.frame()
    } else {
      n_faces[i] <- r$n_faces
      faces[[i]] <- r$faces
      face_area_prop[i] <- r$face_area_prop
    }
  }

  tl_frames$n_faces <- n_faces
  tl_frames$faces <- faces
  tl_frames$face_area_prop <- face_area_prop

  tl_frames
}
