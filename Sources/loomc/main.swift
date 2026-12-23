#if os(Linux) || os(Windows)
import LoomTools

LoomPortableCommandLine.main()
#else
import LoomCommandLine

LoomCommandLine.main()
#endif
