import com.google.zxing.*;
import com.google.zxing.common.HybridBinarizer;
import java.awt.image.BufferedImage;
import java.io.File;
import java.nio.file.*;
import java.util.*;
import javax.imageio.ImageIO;

/** Reads the picture of a song pack with the same QR library the app uses. */
public class QrTest {
  public static void main(String[] a) throws Exception {
    BufferedImage im = ImageIO.read(new File(a[0]));
    int w = im.getWidth(), h = im.getHeight();
    Map<DecodeHintType, Object> hints = new EnumMap<>(DecodeHintType.class);
    hints.put(DecodeHintType.TRY_HARDER, Boolean.TRUE);
    hints.put(DecodeHintType.POSSIBLE_FORMATS, Collections.singletonList(BarcodeFormat.QR_CODE));
    String got = new MultiFormatReader().decode(new BinaryBitmap(new HybridBinarizer(
        new RGBLuminanceSource(w, h, im.getRGB(0, 0, w, h, null, 0, w)))), hints).getText();
    if (!got.equals(new String(Files.readAllBytes(Paths.get(a[1]))).trim())) throw new Exception("wrong text");
    System.out.println("QR pack read correctly, " + got.length() + " characters");
  }
}
