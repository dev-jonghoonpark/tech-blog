require "open3"
require "time"

# 검색엔진·AI 답변 엔진(GEO)에 넘기는 메타데이터를 빌드할 때 채운다.
#
# 1. 수정일: 글의 last_modified_at을 git 이력에서 가져온다. sitemap의 lastmod,
#    JSON-LD의 dateModified, 글 하단의 "수정" 표시에 쓰인다.
#    - 글을 한꺼번에 여러 개 건드린 커밋(저장소 이전, 카테고리 일괄 변경 등)은 내용 수정이
#      아니므로 BULK_COMMIT_MIN개 이상 바꾼 커밋은 건너뛴다.
#    - CI에서는 checkout의 fetch-depth가 0이어야 이력이 보인다. 이력이 없으면 아무것도 하지 않는다.
# 2. 카테고리 페이지: 검색 결과에 나올 description을 만든다.
# 3. 페이지네이션(/page2/ ...): sitemap에서 뺀다. 홈(/)만 넣는다.
# 4. 본문 이미지: 첫 이미지를 뺀 나머지에 loading="lazy"를 붙인다.
module Seo
  BULK_COMMIT_MIN = 5

  # { "_posts/파일.md" => Time } (가장 최근의, 일괄 커밋이 아닌 커밋 시각)
  def self.git_modified_times(source)
    out, status = Open3.capture2(
      "git", "-c", "core.quotepath=false", "log", "--format=@%cI", "--name-only", "--", "_posts",
      chdir: source, err: File::NULL
    )
    return {} unless status.success?

    commits = []
    out.each_line(chomp: true) do |line|
      if line.start_with?("@")
        commits << [Time.iso8601(line[1..]), []]
      elsif !line.empty? && commits.any?
        commits.last[1] << line
      end
    end

    times = {}
    commits.each do |time, files|
      next if files.size >= BULK_COMMIT_MIN

      files.each { |f| times[f] ||= time }
    end
    times
  rescue StandardError => e
    Jekyll.logger.warn "Seo:", "git 이력을 읽지 못해 수정일을 건너뜁니다 (#{e.message})"
    {}
  end

  def self.lazy_images(html)
    first = true
    html.gsub(/<img\b(?![^>]*\bloading=)/) do |tag|
      if first
        first = false
        tag
      else
        %(<img loading="lazy" decoding="async")
      end
    end
  end

  class Generator < Jekyll::Generator
    safe true
    priority :lowest

    def generate(site)
      times = Seo.git_modified_times(site.source)
      site.posts.docs.each do |post|
        next if post.data["last_modified_at"]

        modified = times[post.relative_path]
        # 발행 당일의 손질은 수정으로 치지 않는다.
        next unless modified && modified.to_date > post.date.to_date

        post.data["last_modified_at"] = modified
      end

      site.pages.each do |page|
        if page.data["layout"] == "category"
          category = page.data["category"] || page.data["title"]
          count = (site.categories[category] || []).size
          page.data["description"] ||=
            "#{site.config['title']}의 '#{category}' 카테고리 글 #{count}개를 최신순으로 모았습니다."
        end
      end
    end
  end
end

# jekyll-paginate도 priority가 :lowest라 Generator 안에서는 /pageN/이 아직 없을 수 있다.
Jekyll::Hooks.register :site, :pre_render do |site|
  site.pages.each do |page|
    page.data["sitemap"] = false if page.pager && page.url != "/"
  end
end

Jekyll::Hooks.register :posts, :post_convert do |doc|
  doc.content = Seo.lazy_images(doc.content) if doc.content.include?("<img")
end
