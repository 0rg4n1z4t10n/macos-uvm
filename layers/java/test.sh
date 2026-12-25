#!/bin/bash
. "$(dirname "$0")/../tools/lib.sh"
check version java -version
cat > Hello.java <<'JAVA'
import java.net.URI;
import java.net.http.*;
import java.security.MessageDigest;
import java.util.HexFormat;
import java.util.stream.IntStream;

public class Hello {
    public static void main(String[] a) throws Exception {
        if (a.length > 0) {
            var c = HttpClient.newHttpClient();
            var r = c.send(HttpRequest.newBuilder(URI.create("https://repo.maven.apache.org/maven2/junit/junit/maven-metadata.xml")).build(), HttpResponse.BodyHandlers.ofString());
            System.out.println(r.statusCode());
            return;
        }
        var d = MessageDigest.getInstance("SHA-256").digest("abc".getBytes());
        System.out.println(HexFormat.of().formatHex(d).substring(0, 8) + " " + IntStream.rangeClosed(1, 1000).parallel().sum());
    }
}
JAVA
check javac javac Hello.java
same run "ba7816bf 500500" java -cp . Hello
printf 'Main-Class: Hello\n' > m.txt
check jar jar cfm hello.jar m.txt Hello.class
same run-jar "ba7816bf 500500" java -jar hello.jar
same image "ba7816bf 500500" java -Djava.awt.headless=true Hello.java
cat > Draw.java <<'JAVA'
import java.awt.*;
import java.awt.image.BufferedImage;

public class Draw {
    public static void main(String[] a) {
        var i = new BufferedImage(80, 20, BufferedImage.TYPE_INT_RGB);
        var g = i.createGraphics();
        g.setFont(new Font("SansSerif", Font.PLAIN, 14));
        g.drawString("text", 2, 15);
        int n = 0;
        for (int x = 0; x < 80; x++) for (int y = 0; y < 20; y++) if ((i.getRGB(x, y) & 0xffffff) != 0) n++;
        System.out.println(n > 20 ? "drawn" : "empty");
    }
}
JAVA
same fonts drawn java -Djava.awt.headless=true Draw.java
[ "${NET:-1}" = 1 ] && same https 200 java -cp . Hello https
finish
