import java.nio.file.Files;
import java.nio.file.Path;
import java.security.KeyStore;
import java.security.MessageDigest;
import java.security.PrivateKey;
import java.security.Signature;
import java.util.Arrays;
import java.util.HexFormat;
import java.util.Properties;

// Uses the same ignored signing configuration as android/app/build.gradle.kts.
// No secret is passed in argv, printed to the terminal or copied into artifacts.
class SignUpdate {
    public static void main(String[] args) {
        try {
            sign(Path.of(args[0]));
        } catch (Exception failure) {
            System.err.println("Update signing failed. Check the production signing configuration.");
            System.exit(1);
        }
    }

    private static void sign(Path manifest) throws Exception {
        var props = new Properties();
        try (var input = Files.newInputStream(Path.of("android/key.properties"))) {
            props.load(input);
        }
        var file = Path.of("android/app").resolve(props.getProperty("storeFile"));
        var password = props.getProperty("storePassword").toCharArray();
        var keyPassword = props.getProperty("keyPassword").toCharArray();
        try {
            var store = KeyStore.getInstance(file.toFile(), password);
            var alias = props.getProperty("keyAlias");
            var certificate = store.getCertificate(alias);
            var digest = MessageDigest.getInstance("SHA-256").digest(certificate.getEncoded());
            if (!HexFormat.of().formatHex(digest).equals(
                    "ddebe531c293fb4a84a0fa1423cb7d660d14c01ff444920990dcec255e689748")) {
                throw new SecurityException();
            }
            var key = (PrivateKey) store.getKey(alias, keyPassword);
            var algorithm = key.getAlgorithm().equals("EC") ? "SHA256withECDSA" : "SHA256withRSA";
            var signature = Signature.getInstance(algorithm);
            var bytes = Files.readAllBytes(manifest);
            signature.initSign(key);
            signature.update(bytes);
            var proof = signature.sign();
            signature.initVerify(certificate.getPublicKey());
            signature.update(bytes);
            if (!signature.verify(proof)) throw new SecurityException();
            Files.write(manifest.resolveSibling("update-manifest.json.sig"), proof);
        } finally {
            Arrays.fill(password, '\0');
            Arrays.fill(keyPassword, '\0');
        }
    }
}
