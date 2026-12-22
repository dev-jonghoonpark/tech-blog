# front matter에 `draft: true`가 있는 글을 "링크로만 열리는 초안"으로 만든다.
#
# 1. 목록에서 숨기기: site.posts에서 빼낸다. 그래서 메인 목록(페이지네이션), 카테고리·태그
#    페이지, feed.xml, atom.xml, search.json처럼 site.posts를 도는 곳에는 나오지 않는다.
#    대신 별도 컬렉션(draft_posts)에 넣어서 렌더링·출력은 그대로 한다. 문서가 속한
#    컬렉션은 여전히 posts라서 URL도 원래 permalink(/:year/:month/:day/:slug)를 쓴다.
# 2. 검색엔진: sitemap: false로 사이트맵에서 빼고, head.html이 noindex 메타 태그를 붙인다.
# 3. 화면: _layouts/draft.html(헤더·네비게이션 없이 본문만)을 쓴다. 본문 마크업과 CSS는
#    일반 글과 같은 _includes/post_section.html, inline.scss를 쓴다.
# 4. 캐시: 초안은 계속 고쳐지므로 서비스 워커가 캐시하지 않게 한다.
#    - 페이지와 이미지 폴더(assets/images/<글 파일명>/)를 precache 목록에서 뺀다.
#    - service-worker.js 앞에 self.__draftPaths를 넣고, service-worker.js(소스)가
#      이 경로들을 NetworkOnly + cache: 'no-store'로 처리한다.
# 5. 목록: _pages/draft.md(/draft)가 draft_posts 컬렉션을 모아 보여 준다. 네비게이션에는
#    없고, robots.txt의 Disallow와 noindex로 수집을 막는다. 이 페이지도 캐시하지 않는다.

module DraftPosts
  def self.paths(site)
    site.config["draft_post_paths"] ||= []
  end
end

Jekyll::Hooks.register :site, :post_read do |site|
  drafts, published = site.posts.docs.partition { |doc| doc.data["draft"] }
  DraftPosts.paths(site).clear

  pwa = (site.config["pwa"] ||= {})
  ignores = (pwa["precache_glob_ignores"] ||= [])

  # 초안 목록 페이지(_pages/draft.md)도 초안이 생기고 빠질 때마다 바뀌므로 캐시하지 않는다.
  ignores.push("draft.html")
  DraftPosts.paths(site).push("/draft")

  hidden = site.collections["draft_posts"] ||= Jekyll::Collection.new(site, "draft_posts")
  hidden.docs.clear
  if drafts.empty?
    ignores.uniq!
    next
  end

  site.posts.docs.replace(published)

  drafts.each do |doc|
    doc.data["sitemap"] = false
    doc.data["layout"] = "draft"
    hidden.docs << doc

    html = doc.destination(site.dest).sub("#{site.dest}/", "")
    image_dir = "assets/images/#{doc.basename_without_ext}"
    ignores.push(html, "#{image_dir}/**/*")
    DraftPosts.paths(site).push(doc.url, "/#{image_dir}/")

    Jekyll.logger.info "Draft:", "#{doc.relative_path} -> #{doc.url}"
  end
  ignores.uniq!
end

# jekyll-pwa-plugin이 service-worker.js를 쓴 다음에 실행되도록 우선순위를 낮춘다.
Jekyll::Hooks.register :site, :post_write, priority: :low do |site|
  sw = site.in_dest_dir("service-worker.js")
  next unless File.exist?(sw)

  File.write(sw, "self.__draftPaths = #{DraftPosts.paths(site).to_json};\n" + File.read(sw))
end
