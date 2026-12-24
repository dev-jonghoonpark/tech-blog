# 긴 인라인 코드에 long-code 클래스를 붙인다.
#
# 인라인 코드는 CSS에서 white-space: nowrap으로 줄바꿈을 막는다. 그래야
# -XX:+EliminateAllocations 같은 플래그가 '-' 뒤에서 끊기지 않는다. 하지만 파일 경로나
# JWT 토큰처럼 본문 폭보다 긴 인라인 코드는 줄바꿈을 막으면 본문 밖으로 넘친다.
# CSS만으로는 길이를 알 수 없으므로, 보이는 글자 수가 LIMIT를 넘는 인라인 코드에만
# 클래스를 붙이고 _main.scss의 code.long-code 규칙이 줄바꿈을 다시 허용한다.
#
# 인라인 코드는 kramdown이 <code class="language-* highlighter-rouge">로 렌더링하고,
# 코드 블록은 <pre class="syntax"><code>로 렌더링하므로 클래스로 둘을 구분한다.
require 'cgi'

module LongInlineCode
  LIMIT = 40
  PATTERN = %r{<code class="([^"]*\bhighlighter-rouge\b[^"]*)">(.*?)</code>}m

  def self.mark(output)
    output.gsub(PATTERN) do
      # 아래에서 gsub를 또 부르면 Regexp.last_match가 덮어써지므로 먼저 꺼내 둔다.
      m = Regexp.last_match
      whole, classes, inner = m[0], m[1], m[2]
      text = CGI.unescapeHTML(inner.gsub(/<[^>]+>/, ''))
      if text.length > LIMIT
        %(<code class="#{classes} long-code">#{inner}</code>)
      else
        whole
      end
    end
  end
end

Jekyll::Hooks.register [:documents, :pages], :post_render do |doc|
  next unless doc.output_ext == '.html' && doc.output
  doc.output = LongInlineCode.mark(doc.output)
end
