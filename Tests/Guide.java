import java.util.List;
public class Guide {
    public String homeContent(boolean filter) {
        return "{\"class\":[{\"type_id\":\"film\",\"type_name\":\"Films\"}]}";
    }
    public String categoryContent(String id, String page, boolean filter, java.util.Map<String,String> extra) {
        return "{\"list\":[{\"vod_id\":\"" + id + page + "\",\"vod_name\":\"Demo\"}]}";
    }
    public String homeVideoContent() {
        return "{\"list\":[{\"vod_name\":\"Ruins\",\"vod_id\":\"7\"}]}";
    }
    public String searchContent(String key, boolean quick) {
        if (key==null || key.isEmpty()) return "{\"list\":[]}";
        key=key.trim();
        int at=key.indexOf(':');
        if(at>=0) key=key.substring(at+1);
        key=key.replace('_',' ');
        return "{\"list\":[{\"vod_name\":\"".concat(new StringBuilder().append(key).toString()).concat("\",\"vod_id\":\"7\"}]}");
    }
    public String detailContent(List<String> ids) {
        return "{\"list\":[{\"vod_name\":\"Ruins\",\"vod_id\":\"".concat(ids.get(0)).concat("\",\"vod_play_url\":\"正片$guide\"}]}");
    }
    public String playerContent(String flag,String id,List<String> flags) {
        return "{\"url\":\"https://example.org/" + id + ".mp4\"}";
    }
}
