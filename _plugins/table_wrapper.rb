require "cgi"

# 표를 가로 스크롤 상자(.table-wrapper)로 감싸고, 셀 글자 길이에 따라 클래스를 붙인다.
# CSS만으로는 "짧은 셀은 줄바꿈 금지, 긴 셀은 최소 폭 보장"을 구분할 수 없어서, 좁은 화면에서
# 긴 셀이 한 글자 폭까지 찌그러지기 때문이다. (스타일은 _sass/_main.scss의 .table-wrapper)
module TableWrapper
  SHORT_MAX = 16 # 한글은 2칸, 영문·숫자는 1칸으로 센 폭
  LONG_MIN = 40
  CODE_MAX = 36 # 코드 하나만 있는 셀은 식별자가 끊기지 않게 더 길어도 한 줄로 둔다

  def self.cell_class(html)
    width = html.split(/<br\s*\/?>/i).map { |line| text_width(line) }.max || 0
    short_max = html.match?(/\A\s*<code[^>]*>[^<]*<\/code>\s*\z/) ? CODE_MAX : SHORT_MAX
    return "cell-short" if width <= short_max

    width >= LONG_MIN ? "cell-long" : "cell-medium"
  end

  def self.text_width(html)
    text = CGI.unescapeHTML(html.gsub(/<[^>]+>/, "")).strip
    text.each_char.sum { |c| c.ord >= 0x1100 ? 2 : 1 }
  end

  def self.wrap(output)
    output.gsub(/<table>.*?<\/table>/m) do |table|
      cells = table.gsub(/<td((?:\s[^>]*)?)>(.*?)<\/td>/m) do
        attrs, body = Regexp.last_match(1), Regexp.last_match(2)
        next Regexp.last_match(0) if attrs.include?("class=")

        %(<td class="#{cell_class(body)}"#{attrs}>#{body}</td>)
      end
      %(<div class="table-wrapper">#{cells}</div>)
    end
  end
end

Jekyll::Hooks.register :documents, :post_render do |doc|
  doc.output = TableWrapper.wrap(doc.output) if doc.output&.include?("<table>")
end
