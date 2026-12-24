require 'set'
require 'erb'

module Jekyll
  # 태그 페이지(/tag/<태그>/)를 만들고, /tags 페이지가 쓸 색인 데이터(site.data['tag_index'])를 계산한다.
  #
  # SEO 기준: 글이 INDEXABLE_MIN개 미만인 태그 페이지는 내용이 얇아서(thin content)
  # 검색 결과에 노출할 가치가 낮다. 이런 페이지는 noindex, follow로 두어 링크는 따라가되
  # 색인은 하지 않게 하고 sitemap에서도 뺀다. 태그 1,000여 개가 글 1개짜리라 이 구분이 중요하다.
  class TagPageGenerator < Generator
    safe true
    priority :low

    INDEXABLE_MIN = 3
    POPULAR_MIN = 3
    RELATED_LIMIT = 12

    HANGUL_INITIALS = %w[ㄱ ㄲ ㄴ ㄷ ㄸ ㄹ ㅁ ㅂ ㅃ ㅅ ㅆ ㅇ ㅈ ㅉ ㅊ ㅋ ㅌ ㅍ ㅎ].freeze
    # 쌍자음은 예사소리 묶음에 넣는다 (ㄲ → ㄱ).
    INITIAL_MERGE = { 'ㄲ' => 'ㄱ', 'ㄸ' => 'ㄷ', 'ㅃ' => 'ㅂ', 'ㅆ' => 'ㅅ', 'ㅉ' => 'ㅈ' }.freeze
    GROUP_ORDER = (('A'..'Z').to_a + %w[ㄱ ㄴ ㄷ ㄹ ㅁ ㅂ ㅅ ㅇ ㅈ ㅊ ㅋ ㅌ ㅍ ㅎ] + ['#']).freeze

    def generate(site)
      posts_by_tag = Hash.new { |h, k| h[k] = [] }
      site.posts.docs.each do |post|
        (post.data['tags'] || []).each { |tag| posts_by_tag[tag.to_s] << post }
      end

      related = related_tags(site)

      entries = posts_by_tag.map do |tag, posts|
        { 'name' => tag, 'count' => posts.size, 'url' => self.class.tag_url(tag), 'group' => self.class.group_of(tag) }
      end

      posts_by_tag.each do |tag, posts|
        site.pages << TagPage.new(site, site.source, tag, posts.size, related[tag], posts_by_tag)
      end

      redirect_old_tags(site, posts_by_tag)

      groups = entries.group_by { |e| e['group'] }
      site.data['tag_index'] = {
        'total_tags' => entries.size,
        'total_posts' => site.posts.docs.size,
        'popular' => entries.select { |e| e['count'] >= POPULAR_MIN }
                            .sort_by { |e| [-e['count'], e['name'].downcase] },
        'groups' => GROUP_ORDER.select { |g| groups.key?(g) }.map do |g|
          { 'key' => g, 'id' => g == '#' ? 'etc' : g, 'tags' => groups[g].sort_by { |e| [e['name'].downcase, e['name']] } }
        end
      }
    end

    def self.tag_url(tag)
      "/tag/#{ERB::Util.url_encode(tag)}/"
    end

    def self.group_of(tag)
      ch = tag.to_s.strip[0]
      return '#' if ch.nil?
      return ch.upcase if ch =~ /[A-Za-z]/

      code = ch.ord
      if code.between?(0xAC00, 0xD7A3)
        initial = HANGUL_INITIALS[(code - 0xAC00) / 588]
        return INITIAL_MERGE.fetch(initial, initial)
      end
      '#'
    end

    private

    # 표기를 통일하며 없앤 태그(_data/tag_aliases.yml)의 옛 주소를 새 태그 페이지로 넘긴다.
    # 대소문자만 다른 주소라, 대소문자를 구분하지 않는 파일 시스템(macOS 기본값 등)에서는
    # 새 태그 페이지를 덮어쓰게 되므로 만들지 않는다. (배포 빌드는 Linux라 만들어진다.)
    def redirect_old_tags(site, posts_by_tag)
      return if File.exist?(__FILE__.swapcase)

      (site.data['tag_aliases'] || {}).each do |old, new|
        next if posts_by_tag.key?(old.to_s) || !posts_by_tag.key?(new.to_s)

        site.pages << TagRedirectPage.new(site, old.to_s, self.class.tag_url(new.to_s))
      end
    end

    # 같은 글에 함께 붙은 횟수가 많은 태그를 관련 태그로 본다.
    def related_tags(site)
      co = Hash.new { |h, k| h[k] = Hash.new(0) }
      site.posts.docs.each do |post|
        tags = (post.data['tags'] || []).map(&:to_s).uniq
        tags.each { |a| tags.each { |b| co[a][b] += 1 unless a == b } }
      end
      co.transform_values { |h| h.sort_by { |t, n| [-n, t] }.first(RELATED_LIMIT).map(&:first) }
    end
  end

  class TagPage < Page
    def initialize(site, base, tag, count, related, posts_by_tag)
      @site = site
      @base = base
      @dir  = File.join('tag', tag)
      @name = 'index.html'

      self.process(@name)
      self.read_yaml(File.join(base, '_layouts'), 'tag.html')
      self.data['tag'] = tag
      self.data['tag_count'] = count
      self.data['title'] = "#{tag} 태그 글 모음"
      self.data['description'] = "#{site.config['title']}에서 '#{tag}' 태그가 붙은 글 #{count}개를 최신순으로 모았습니다."
      self.data['related_tags'] = (related || []).map do |t|
        { 'name' => t, 'count' => posts_by_tag[t].size, 'url' => TagPageGenerator.tag_url(t) }
      end

      if count < TagPageGenerator::INDEXABLE_MIN
        self.data['noindex'] = true
        self.data['robots_follow'] = true
        self.data['sitemap'] = false
      else
        self.data['sitemap'] = true
      end
    end
  end

  class TagRedirectPage < PageWithoutAFile
    def initialize(site, old_tag, target)
      super(site, site.source, File.join('tag', old_tag), 'index.html')
      self.data['layout'] = nil
      self.data['sitemap'] = false
      self.content = <<~HTML
        <!doctype html>
        <html lang="ko">
        <head>
        <meta charset="utf-8">
        <title>#{target} 로 이동</title>
        <link rel="canonical" href="#{site.config['url']}#{target}">
        <meta name="robots" content="noindex">
        <meta http-equiv="refresh" content="0; url=#{target}">
        <script>location.replace("#{target}");</script>
        </head>
        <body><a href="#{target}">태그 페이지로 이동</a></body>
        </html>
      HTML
    end
  end
end
