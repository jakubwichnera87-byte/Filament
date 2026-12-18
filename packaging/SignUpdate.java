import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.KeyStore;
import java.security.MessageDigest;
import java.security.PrivateKey;
import java.security.Signature;
import java.util.Arrays;
import java.util.HexFormat;
import java.util.List;

// Run with a local JDK 17+ after BOTH installers have been built and tested.
// Sign only the fixed, versioned list of file hashes. No keys go into GitHub.
class SignUpdate {
    private static String hash(Path file) throws Exception {
        var sha = MessageDigest.getInstance("SHA-256");
        try (var input = Files.newInputStream(file)) {
            var buffer = new byte[65536];
            int n;
            while ((n = input.read(buffer)) != -1) sha.update(buffer, 0, n);
        }
        return HexFormat.of().formatHex(sha.digest());
    }

    public static void main(String[] args) throws Exception {
        if (args.length != 2 || !args[0].matches("(?:0|[1-9]\\d{0,6})(?:\\.(?:0|[1-9]\\d{0,6})){2}")) {
            throw new IllegalArgumentException("java packaging/SignUpdate.java VERSION DIRECTORY");
        }
        var dir = Path.of(args[1]);
        var sums = new StringBuilder();
        for (String name : List.of("Filament-" + args[0] + ".apk",
                                   "Filament-Setup-" + args[0] + "-x64.exe")) {
            var file = dir.resolve(name);
            if (!Files.isRegularFile(file) || Files.size(file) == 0 || Files.size(file) > 256L * 1024 * 1024) {
                throw new IllegalArgumentException(name);
            }
            sums.append(hash(file)).append("  ").append(name).append('\n');
        }
        var payload = sums.toString().getBytes(StandardCharsets.US_ASCII);
        var password = System.getenv("FILAMENT_PASSWORD").toCharArray();
        try {
            var store = KeyStore.getInstance("PKCS12");
            try (var in = Files.newInputStream(Path.of(System.getenv("FILAMENT_STORE_FILE")))) {
                store.load(in, password);
            }
            var signature = Signature.getInstance("SHA256withRSA");
            signature.initSign((PrivateKey)store.getKey("filament", password));
            signature.update(payload);
            byte[] sig = signature.sign();
            signature.initVerify(store.getCertificate("filament"));
            signature.update(payload);
            if (!signature.verify(sig)) throw new SecurityException("Invalid signature");
            Files.write(dir.resolve("SHA256SUMS.txt"), payload);
            Files.write(dir.resolve("SHA256SUMS.txt.sig"), sig);
        } finally {
            Arrays.fill(password, '\0');
        }
    }
}
