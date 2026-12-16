I have live-cell imaging data from an Incucyte instrument: six 384-well plates of MCF10A cells treated with eight drugs, with a cell count read on the same wells every four hours.

The input is in ./data (read only):
- manifest_20160421.xlsx is the manifest, which links each plate to its template and its cell line;
- Template_20160421_308.xlsx is the treatment template, the same for all six plates;
- the six files "MN20160421_X01 total.xlsx" to "MN20160421_X06 total.xlsx" are the Incucyte exports, one per plate.

The time axis already starts at treatment, so 0 h is the first image after dosing. There are no annotation files.

Compute growth rates for an early window (0 to 24 h) and a late window (24 to 72 h), in hours after treatment. Normalize each window to the growth rate of the DMSO control in the same window, and give the normalized values as GR values. I want one comparison per drug, showing DMSO and every tested concentration of that drug. Give me the growth-rate tables and the plots.

Write every deliverable into ./out. Work only inside this folder.
