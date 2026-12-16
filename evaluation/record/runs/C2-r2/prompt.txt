./data/PRISMBroadScreen.qs2 is a processed dose-response screen. I want one more metric in it: the area under the viability curve for every drug and cell line. My function for it is in ./data/auc_viability.R: it takes the averaged responses of one drug and one cell line and returns the value. Please use it without changing what it computes, and keep its result in the dataset as a new assay beside the existing ones. Save the dataset as ./out/with_auc.qs2. Also write a short note ./out/notes.md that says whether the stored fit can be run again later from the saved file alone.

Nobody can answer questions while you work, so decide yourself wherever a choice is open and mention each such choice in your final reply.

The input is in ./data (read only). Write every deliverable into ./out. Work only inside this folder.
