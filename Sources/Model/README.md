# Prostate zone model

`prostate_zones.prnet` holds the weights of **prostate_mri_anatomy 0.3.1** from the MONAI Model Zoo
(Lisa C. Adams, Keno K. Bressem; MONAI Consortium), Apache License 2.0 (`LICENSE-model.txt`).
Trained on Prostate158: Adams LC, Makowski MR, Engel G, et al. *Prostate158 - An expert-annotated 3T MRI
dataset and algorithm for prostate cancer detection.* Comput Biol Med 2022;148:105817.

Changed: converted with `Tools/convert_model.py` (batch normalisation folded into the convolutions, weights
stored as 8-bit integers with a scale per channel). On a test patch the result gives the same label as the
original in 99.95 % of voxels.
