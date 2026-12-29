# Feature Glossary

Tidylens computes classical visual features from extracted film frames.

| Family | Functions | Interpretation |
|--------|-----------|----------------|
| Brightness | `frame_extract_brightness()` | Overall lightness/darkness |
| Color | `frame_extract_colourfulness()`, `frame_extract_warmth()`, `frame_extract_hue_histogram()` | Palette intensity, warm/cool balance, hue distribution |
| Dominant color | `frame_extract_dominant_color()` | Average color of the most common RGB group in the frame, and its share of pixels |
| Composition | `frame_extract_fluency_metrics()`, `frame_extract_rule_of_thirds()`, `frame_extract_center_bias()` | Symmetry, balance, thirds alignment, centeredness |
| Texture | `frame_extract_glcm()`, `frame_extract_sharpness()`, `frame_extract_contrast()` | Haralick co-occurrence stats, focus/blur, RMS/Michelson contrast |
| Vector representation | `frame_extract_color_histogram()`, `frame_extract_lbp_histogram()` | Normalized RGB / LBP histograms for similarity or clustering |

This glossary reflects v4.x: formula-based visual features only, with no CNNs or trained models.
