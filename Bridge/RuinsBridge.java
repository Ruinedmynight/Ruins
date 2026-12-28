import com.sun.net.httpserver.*;
import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.util.*;
import java.util.concurrent.*;
import java.security.SecureRandom;
import java.security.MessageDigest;
import java.lang.reflect.*;
import static java.nio.charset.StandardCharsets.UTF_8;

// A local allowlist of desktop JVM spiders. No classes, paths or JARs are loaded from requests.
public final class RuinsBridge {
    static final Map<String,Object> plugins = new HashMap<>();
    static final List<URLClassLoader> loaders = new ArrayList<>();
    static String token, origin;
    static final Path here=Path.of("").toAbsolutePath();
    static String encode(String value){return URLEncoder.encode(value,UTF_8);}
    static String clean(String value){return value.replace("\\","\\\\").replace("\"","\\\"").replace("\n"," ").replace("\r"," ");}
    static String invoke(Object p,String name,Object[]... candidates)throws Exception {
        for(Object[] args:candidates) for(Method m:p.getClass().getMethods()){
            if(!m.getName().equals(name)||m.getParameterCount()!=args.length||Modifier.isStatic(m.getModifiers()))continue;
            try{return Objects.toString(m.invoke(p,args),"");}catch(IllegalArgumentException ignored){}
        }
        if(name.equals("init"))return "";
        throw new NoSuchMethodException(name);
    }
    static void load() throws Exception {
        Properties cfg=new Properties();
        try(var r=Files.newBufferedReader(here.resolve("plugins.properties"))){cfg.load(r);}
        for(String id:cfg.stringPropertyNames()){
            if(!id.startsWith("csp_")||!id.matches("csp_[A-Za-z0-9_]+"))continue;
            String[] pieces=cfg.getProperty(id).split("\\|",3);
            Path file=here.resolve(pieces[0]).toRealPath();
            if(!file.startsWith(here.resolve("plugins").toRealPath())||!file.toString().endsWith(".jar"))throw new IOException("Use plugins/*.jar");
            var loader=new URLClassLoader(new URL[]{file.toUri().toURL()},RuinsBridge.class.getClassLoader());
            loaders.add(loader);
            try{
                Object plugin=Class.forName(pieces[1],true,loader).getConstructor().newInstance();
                String opt=pieces.length==3?pieces[2]:"";
                invoke(plugin,"init",new Object[]{opt},new Object[]{null,opt},new Object[]{});
                plugins.put(id,plugin);
                System.out.println("Loaded "+id);
            }catch(Exception|LinkageError e){System.err.println("Cannot load "+id+" ("+e.getClass().getSimpleName()+"). A desktop JVM-compatible class is required.");}
        }
    }
    static String handle(Map<String,String> data) throws Exception {
        Object plugin=plugins.get(data.get("site"));
        if(plugin==null)throw new NoSuchElementException();
        String id=data.getOrDefault("id",""),wd=data.getOrDefault("wd",""),pg=data.getOrDefault("pg","1");
        synchronized(plugin) {
            return switch(data.getOrDefault("op","")){
                case "home" -> invoke(plugin,"homeVideoContent",new Object[]{});
                case "search" -> invoke(plugin,"searchContent",new Object[]{wd,false,pg},new Object[]{wd,false});
                case "detail" -> invoke(plugin,"detailContent",new Object[]{List.of(id)},new Object[]{id});
                case "play" -> invoke(plugin,"playerContent",new Object[]{data.getOrDefault("flag",""),id,new ArrayList<String>()},new Object[]{data.getOrDefault("flag",""),id});
                default -> throw new IllegalArgumentException();
            };
        }
    }
    static void send(HttpExchange e,int status,String type,byte[] data)throws IOException{
        e.getResponseHeaders().set("Content-Type",type);
        e.getResponseHeaders().set("Cache-Control","no-store");
        e.sendResponseHeaders(status,data.length);
        e.getResponseBody().write(data);
    }
    static void json(HttpExchange e,int status,String body)throws IOException{send(e,status,"application/json; charset=utf-8",body.getBytes(UTF_8));}
    static void serve(HttpExchange e)throws IOException {
        try(e){
            String path=e.getRequestURI().getPath();
            if(path.equals("/rpc") && e.getRequestMethod().equals("POST")){
                String input=Objects.toString(e.getRequestHeaders().getFirst("Authorization"),"");
                if(!MessageDigest.isEqual(input.getBytes(UTF_8),("Bearer "+token).getBytes(UTF_8))){json(e,401,"{}");return;}
                byte[] body=e.getRequestBody().readNBytes(65537);
                if(body.length>65536){json(e,413,"{}");return;}
                String result;
                try{
                    Map<String,String> m=new HashMap<>();
                    for(String item:new String(body,UTF_8).split("&")){
                        String[] v=item.split("=",2);
                        if(v.length==2)m.put(v[0],URLDecoder.decode(v[1],UTF_8));
                    }
                    result=handle(m);
                }catch(NoSuchElementException ex){json(e,404,"{}");return;}
                catch(Exception|LinkageError ex){json(e,422,"{}");return;}
                json(e,200,result);return;
            }
            if(!e.getRequestMethod().equals("GET")&&!e.getRequestMethod().equals("HEAD")){json(e,405,"{}");return;}
            switch(path){
                case "/tvbox.json" -> {
                    StringJoiner sites=new StringJoiner(",");
                    sites.add("{\"name\":\"JS Demo\",\"type\":3,\"api\":\"./sample.js\",\"ext\":\""+origin+"\"}");
                    for(String id:plugins.keySet())sites.add("{\"name\":\""+clean(id)+"\",\"type\":3,\"api\":\""+clean(id)+"\"}");
                    json(e,200,"{\"sites\":["+sites+"]}");
                }
                case "/sample.js" -> send(e,200,"application/javascript",Files.readAllBytes(here.resolve("sample.js")));
                case "/index.json" -> json(e,200,"{\"list\":[{\"vod_id\":\"sunset\",\"vod_name\":\"落日航线 · JS\",\"vod_remarks\":\"本地网页示例\"}]}");
                case "/watch.html" -> send(e,200,"text/html; charset=utf-8","<!doctype html><title>Ruins</title><video controls src=\"/sunset.mp4\"></video>".getBytes(UTF_8));
                case "/sunset.mp4" -> {
                    Path file=here.resolve("sunset.mp4");
                    if(!Files.exists(file)){json(e,404,"{}");return;}
                    byte[] bytes=Files.readAllBytes(file);
                    int start=0,end=bytes.length-1;
                    String range=e.getRequestHeaders().getFirst("Range");
                    e.getResponseHeaders().set("Accept-Ranges","bytes");
                    e.getResponseHeaders().set("Content-Type","video/mp4");
                    boolean partial=range!=null && range.matches("bytes=[0-9]{1,9}-[0-9]{0,9}");
                    if(partial){
                        String[] parts=range.substring(6).split("-",-1);
                        start=Integer.parseInt(parts[0]);
                        if(!parts[1].isEmpty())end=Math.min(end,Integer.parseInt(parts[1]));
                        if(start>end){e.sendResponseHeaders(416,-1);return;}
                        e.getResponseHeaders().set("Content-Range","bytes "+start+"-"+end+"/"+bytes.length);
                    }
                    int count=end-start+1;
                    e.getResponseHeaders().set("Content-Length",String.valueOf(count));
                    if(e.getRequestMethod().equals("HEAD")){e.sendResponseHeaders(200,-1);return;}
                    e.sendResponseHeaders(partial?206:200,count);
                    e.getResponseBody().write(bytes,start,count);
                }
                default -> json(e,404,"{}");
            }
        }
    }
    public static void main(String[] args)throws Exception {
        String host=args.length>0?args[0]:"127.0.0.1";
        InetAddress ip=InetAddress.getByName(host);
        if(!(ip instanceof Inet4Address)||!(ip.isSiteLocalAddress()||ip.isLoopbackAddress()))throw new IllegalArgumentException("Choose a private IPv4 address");
        int port=args.length>1?Integer.parseInt(args[1]):17606;
        origin="http://"+ip.getHostAddress()+":"+port;
        System.setProperty("ruins.origin",origin);
        load();
        byte[] random=new byte[18];new SecureRandom().nextBytes(random);
        token=Base64.getUrlEncoder().withoutPadding().encodeToString(random);
        HttpServer server=HttpServer.create(new InetSocketAddress(ip,port),12);
        server.createContext("/",RuinsBridge::serve);
        server.setExecutor(Executors.newFixedThreadPool(6));
        server.start();
        System.out.println("TVBox: "+origin+"/tvbox.json");
        System.out.println("Bridge: "+origin+"/rpc");
        System.out.println("Token: "+token);
        System.out.println("Ctrl+C to stop. Trusted LAN only.");
    }
}
