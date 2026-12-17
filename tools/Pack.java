import java.io.IOException;
import java.io.OutputStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.LocalDateTime;
import java.util.Collections;
import java.util.Map;
import java.util.TreeMap;
import java.util.stream.Stream;
import java.util.zip.CRC32;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;
import java.util.zip.ZipOutputStream;

/**
 * java tools/Pack.java out.apk base.apk dir
 *
 * Adds the files under dir to aapt2's APK. The same input gives the same bytes:
 * fixed times, sorted entries, forward slashes. So anyone can check a build.
 */
class Pack {
    private static final LocalDateTime WHEN = LocalDateTime.of(1981, 1, 1, 1, 1, 2);

    public static void main(String[] args) throws IOException {
        Path dir = Path.of(args[2]);
        Map<String, Path> files = new TreeMap<>();
        try (Stream<Path> walk = Files.walk(dir)) {
            walk.filter(Files::isRegularFile)
                    .forEach(p -> files.put(dir.relativize(p).toString().replace('\\', '/'), p));
        }
        try (ZipFile base = new ZipFile(args[1]);
                OutputStream out = Files.newOutputStream(Path.of(args[0]));
                ZipOutputStream zip = new ZipOutputStream(out)) {
            for (ZipEntry e : Collections.list(base.entries()))
                add(zip, e.getName(), base.getInputStream(e).readAllBytes(), e.getMethod() == ZipEntry.STORED);
            // Native libraries are mapped straight from the APK, so they are stored.
            for (Map.Entry<String, Path> f : files.entrySet())
                add(zip, f.getKey(), Files.readAllBytes(f.getValue()), f.getKey().endsWith(".so"));
        }
    }

    private static void add(ZipOutputStream zip, String name, byte[] bytes, boolean stored) throws IOException {
        ZipEntry entry = new ZipEntry(name);
        entry.setTimeLocal(WHEN);
        entry.setMethod(stored ? ZipEntry.STORED : ZipEntry.DEFLATED);
        if (stored) {
            CRC32 crc = new CRC32();
            crc.update(bytes);
            entry.setSize(bytes.length);
            entry.setCompressedSize(bytes.length);
            entry.setCrc(crc.getValue());
        }
        zip.putNextEntry(entry);
        zip.write(bytes);
        zip.closeEntry();
    }
}
