/*
 * Stands in for OTSVG, a library for letters drawn as SVG that the recovery of 10.14 leaves out. Its CoreText calls the library all the same when the system's
 * disk can be written, by which it tells a recovery from a full macOS, and ends the program. No font has such letters by this one's word.
 */
void *OTSVGTableCreateFromData(void);
void *OTSVGDocumentCreate(void);
void *OTSVGGlyphRecordingCreate(void);
long OTSVGTableGetDocumentIndexForGlyph(void);
void OTSVGTableRelease(void);
void OTSVGDocumentRelease(void);
void OTSVGGlyphRecordingRelease(void);
void OTSVGGlyphRecordingPlaybackRecordingsAtPositions(void);

void *OTSVGTableCreateFromData(void) { return 0; }
void *OTSVGDocumentCreate(void) { return 0; }
void *OTSVGGlyphRecordingCreate(void) { return 0; }
long OTSVGTableGetDocumentIndexForGlyph(void) { return -1; }
void OTSVGTableRelease(void) {}
void OTSVGDocumentRelease(void) {}
void OTSVGGlyphRecordingRelease(void) {}
void OTSVGGlyphRecordingPlaybackRecordingsAtPositions(void) {}
