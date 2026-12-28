(() => {
  const candidates=[]
  function add(value) {
    if(typeof value!=='string'||!value.trim())return
    try{
      const url=new URL(value,document.baseURI)
      if(/^https?:$/.test(url.protocol)&&url.href!==location.href&&!candidates.includes(url.href)) candidates.push(url.href)
    }catch{}
  }
  for(const tag of document.querySelectorAll('video,video source,source[type^="video/"]')){
    add(tag.currentSrc);add(tag.getAttribute('src'));add(tag.getAttribute('data-src'))
  }
  for(const meta of document.querySelectorAll('meta[property="og:video:secure_url"],meta[property="og:video:url"],meta[property="og:video"],meta[itemprop="contentUrl"]')) add(meta.content)
  for(const node of document.querySelectorAll('script[type="application/ld+json"]')) {
    try {
      const doc=JSON.parse(node.textContent)
      for(const item of [].concat(doc,doc?.['@graph']||[])) if(item?.['@type']==='VideoObject') add(item.contentUrl)
    }catch{}
  }
  for(const link of document.querySelectorAll('a[href]')) if(/\.(mp4|mov|m4v|m3u8|webm|mkv)([?#]|$)/i.test(link.href)) add(link.href)
  return candidates.slice(0,30)
})()
