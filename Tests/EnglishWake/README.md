# English wake checks

Run `sh Tests/EnglishWake/run.sh` on macOS to synthesize the target and near misses at two rates and pass them through the microphone conditioner, endpoint detector and acoustic matcher. The simulator playback checks also exercise command-window entry, interruption, echo suppression and stale recognizer callbacks.

`Sources/EnglishWake.bin` contains quantized spectral features, not recordings. Each pattern begins with a byte containing a positive flag in its high bit and the frame count in the other seven bits. Each frame has 16 signed bytes, normalized by 127. The reference set uses local macOS speech synthesis with Samantha, Daniel, Eddy, Flo, Rocko and Sandy at 165 words per minute. Positives are Tova with level and rising intonation. Comparisons include Towa, Tava, Tuba, Nova, Tofu, Toba, Tora, Tover and Toe vah. Daniel's Tover is acoustically identical to Tova and is omitted. Chinese comparison patterns use Tingting at 190 words per minute. The independent Mandarin recognizer remains active.

These are synthetic regression checks. Measure human acceptance, false activations per hour and response latency separately with consenting speakers and real microphone routes before claiming field performance.
