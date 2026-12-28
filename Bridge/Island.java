import java.util.List;
public final class Island {
    public String homeVideoContent(){return searchContent("",false);}
    public String searchContent(String key,boolean quick){
        return "落日航线 · JAR".toLowerCase().contains(key.toLowerCase())?
        "{\"list\":[{\"vod_id\":7,\"vod_name\":\"落日航线 · JAR\"}]}":"{\"list\":[]}";
    }
    public String detailContent(List<String> ids){
        return "{\"list\":[{\"vod_id\":7,\"vod_name\":\"落日航线 · JAR\",\"vod_play_from\":\"JVM\",\"vod_play_url\":\"正片$sunset\"}]}";
    }
    public String playerContent(String flag,String id,List<String> flags){
        return "{\"parse\":0,\"url\":\""+System.getProperty("ruins.origin")+"/sunset.mp4\"}";
    }
}
