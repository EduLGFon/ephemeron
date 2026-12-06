import 'package:ephemeron/features/sync/data/onenote/html_markdown.dart';
import 'package:ephemeron/features/sync/data/shared/body_html.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('onenote html_markdown: headings and inline formatting', () {
    test('rich paragraph round-trips', () {
      const md =
          '# Shopping\n'
          '\n'
          '## Details\n'
          '\n'
          'Get **milk** and *eggs*, ++underlined++ and ~~struck~~ and '
          '==marked== plus `code` and [link](https://example.com).';
      final html = markdownToHtml(md);
      expect(html, contains('<h1>Shopping</h1>'));
      expect(html, contains('<h2>Details</h2>'));
      expect(html, contains('<strong>milk</strong>'));
      expect(html, contains('<em>eggs</em>'));
      expect(html, contains('<u>underlined</u>'));
      expect(html, contains('<s>struck</s>'));
      expect(html, contains('<mark>marked</mark>'));
      expect(html, contains('<code>code</code>'));
      expect(html, contains('<a href="https://example.com">link</a>'));
      expect(htmlToMarkdown(html), md);
    });

    test('full document keeps body and drops head title', () {
      const html =
          '<html><head><title>Page</title></head><body><p>Hi</p></body></html>';
      expect(htmlToMarkdown(html), 'Hi');
    });

    test('highlight and strike paragraph round-trips', () {
      const md = 'This is ==highlighted== and this is ~~gone~~.';
      final html = markdownToHtml(md);
      expect(html, contains('<mark>highlighted</mark>'));
      expect(html, contains('<s>gone</s>'));
      expect(htmlToMarkdown(html), md);
    });

    test('background-color span becomes highlight', () {
      const html = '<p><span style="background-color: yellow;">lit</span></p>';
      expect(htmlToMarkdown(html), '==lit==');
    });

    test('colors and fonts pass through verbatim', () {
      const md =
          '<span style="color: red; font-size: 14pt;">colored</span> '
          'and <font color="blue">old</font> and H<sub>2</sub>O';
      final html = markdownToHtml(md);
      expect(html, contains('<span style="color: red; font-size: 14pt;">'));
      expect(htmlToMarkdown(html), md);
    });

    test('blockquote and code fence round-trip', () {
      const md =
          '> quoted **bold**\n'
          '\n'
          '```dart\n'
          'void main() {}\n'
          '```';
      final html = markdownToHtml(md);
      expect(html, contains('<blockquote>'));
      expect(html, contains('<pre><code class="language-dart">'));
      expect(htmlToMarkdown(html), md);
    });

    test('rule converts', () {
      expect(markdownToHtml('a\n\n---\n\nb'), contains('<hr />'));
      expect(htmlToMarkdown('<p>a</p><hr><p>b</p>'), 'a\n\n---\n\nb');
    });
  });

  group('onenote html_markdown: lists', () {
    test('nested unordered list round-trips', () {
      const md =
          '- alpha\n'
          '  - beta\n'
          '    - gamma\n'
          '  - delta\n'
          '- epsilon';
      final html = markdownToHtml(md);
      // Nesting lives inside the parent item, not as a list sibling.
      expect(html, contains('<li>alpha<ul>'));
      expect(htmlToMarkdown(html), md);
    });

    test('ordered list round-trips with numbering', () {
      const md = '1. first\n2. second\n3. third';
      final html = markdownToHtml(md);
      expect(html, startsWith('<ol>'));
      expect(htmlToMarkdown(html), md);
    });

    test('checkbox list round-trips', () {
      const md = '- [ ] todo\n- [x] done';
      final html = markdownToHtml(md);
      expect(html, contains('<li data-tag="toDo:unchecked">todo</li>'));
      expect(html, contains('<li data-tag="toDo:checked">done</li>'));
      expect(htmlToMarkdown(html), md);
    });

    test('checkbox inputs and OneNote data-tags become tasks', () {
      const html =
          '<ul><li><input type="checkbox" checked> done</li>'
          '<li><input type="checkbox"> todo</li></ul>';
      expect(htmlToMarkdown(html), '- [x] done\n- [ ] todo');
      expect(
        htmlToMarkdown('<p data-tag="toDo:unchecked">Buy milk</p>'),
        '- [ ] Buy milk',
      );
      expect(
        htmlToMarkdown('<p data-tag="toDo:checked">Paid</p>'),
        '- [x] Paid',
      );
    });
  });

  group('onenote html_markdown: tables', () {
    test('pipe table with escaped pipes and alignment round-trips', () {
      const md =
          '| Name | Mid | Num |\n'
          '| --- | :---: | ---: |\n'
          '| a \\| b | c | 3 |';
      final html = markdownToHtml(md);
      expect(html, contains('<table><thead><tr><th>Name</th>'));
      expect(html, contains('<td>a | b</td>'));
      expect(htmlToMarkdown(html), md);
    });

    test('table conversion warns', () {
      const html = '<table><tr><th>a</th></tr><tr><td>b</td></tr></table>';
      final detailed = htmlToMarkdownDetailed(html);
      expect(detailed.output, contains('| a |'));
      expect(detailed.warnings, isNotEmpty);
    });
  });

  group('onenote html_markdown: images and resources', () {
    test('attachment image round-trips', () {
      const md = '![photo](attachment://abc123)';
      final html = markdownToHtml(md);
      expect(
        html,
        contains(
          '<img src="attachment://abc123" alt="photo" '
          'data-attachment-id="abc123" />',
        ),
      );
      expect(htmlToMarkdown(html), md);
    });

    test('remote image round-trips', () {
      const md = '![logo](https://example.com/logo.png)';
      expect(htmlToMarkdown(markdownToHtml(md)), md);
    });

    test('object resource becomes attachment link', () {
      const html =
          '<object data="attachment://file1" '
          'data-attachment-id="file1" type="application/pdf">report</object>';
      final md = htmlToMarkdown(html);
      expect(md, '[report](attachment://file1)');
      expect(htmlToMarkdown(markdownToHtml(md)), md);
    });
  });

  group('onenote html_markdown: ink and unknown passthrough', () {
    test('ink block is preserved verbatim both ways', () {
      const ink = '<ink id="i1"><data>AAAA</data></ink>';
      final md = htmlToMarkdown('<div><p>Hello</p>$ink</div>');
      expect(md, contains('```onenote-ink'));
      expect(md, contains(ink));
      final back = markdownToHtml(md);
      expect(back, contains(ink));
      expect(htmlToMarkdown(back), md);
    });

    test('one-prefixed ink drawing is preserved verbatim', () {
      const ink =
          '<one:InkDrawing inkId="k">'
          '<one:Stroke>1,2 3,4</one:Stroke></one:InkDrawing>';
      final detailed = htmlToMarkdownDetailed('<div>$ink</div>');
      expect(detailed.output, contains('```onenote-ink'));
      expect(detailed.preservedFragments, contains(ink));
      expect(detailed.warnings, isNotEmpty);
      expect(markdownToHtml(detailed.output), contains(ink));
    });

    test('unknown custom tag is preserved verbatim in an opaque block', () {
      const raw = '<mycard color="red">Hi</mycard>';
      final detailed = htmlToMarkdownDetailed('<div>$raw</div>');
      expect(detailed.output, contains('```onenote-raw'));
      expect(detailed.output, contains(raw));
      expect(detailed.preservedFragments, contains(raw));
      final back = markdownToHtml(detailed.output);
      expect(back, contains(raw));
      expect(htmlToMarkdown(back), detailed.output);
    });

    test('detailed result carries warnings and fragments', () {
      const html = '<div><p>Hi</p><ink><d>x</d></ink></div>';
      final detailed = htmlToMarkdownDetailed(html);
      expect(detailed.output, isNotEmpty);
      expect(detailed.preservedFragments.length, 1);
      expect(detailed.warnings, isNotEmpty);
    });
  });

  group('shared body_html', () {
    test('plainTextToHtml paragraphs links and breaks', () {
      expect(plainTextToHtml(''), '');
      expect(
        plainTextToHtml('Hello\nWorld\n\nSecond https://example.com/x'),
        '<p>Hello<br />World</p>'
        '<p>Second <a href="https://example.com/x">'
        'https://example.com/x</a></p>',
      );
    });

    test('htmlToPlainText blocks lists and entities', () {
      expect(
        htmlToPlainText('<p>Hello<br>World</p><ul><li>a</li><li>b</li></ul>'),
        'Hello\nWorld\n- a\n- b',
      );
      expect(htmlToPlainText('<p>a &amp; b</p>'), 'a & b');
    });

    test('sanitizeBodyHtml strips scripts handlers and bad schemes', () {
      const dirty =
          '<p>Hello <script>alert(1)</script>'
          '<a href="javascript:evil()">x</a> '
          '<a href="https://ok.example/" onclick="steal()">ok</a> '
          '<b>bold</b></p><!-- c -->';
      final clean = sanitizeBodyHtml(dirty);
      expect(clean, isNot(contains('script')));
      expect(clean, isNot(contains('onclick')));
      expect(clean, isNot(contains('javascript:')));
      expect(clean, isNot(contains('<!--')));
      expect(clean, contains('<b>bold</b>'));
      expect(clean, contains('<a href="https://ok.example/">ok</a>'));
    });

    test('sanitizeBodyHtml drops dangerous css but keeps safe style', () {
      expect(
        sanitizeBodyHtml('<span style="color: red">x</span>'),
        '<span style="color: red;">x</span>',
      );
      expect(
        sanitizeBodyHtml(
          '<span style="color: red; background-image: url(evil)">x</span>',
        ),
        '<span style="color: red;">x</span>',
      );
      expect(
        sanitizeBodyHtml('<div><unknown-tag>y</unknown-tag></div>'),
        '<div>y</div>',
      );
    });

    test('sanitizeBodyHtml rejects obfuscated dangerous css', () {
      expect(
        sanitizeBodyHtml(
          '<span style="background-image: url (https://evil.example/x)">x</span>',
        ),
        '<span>x</span>',
      );
      expect(
        sanitizeBodyHtml(
          '<span style="background-image: url\t(https://evil.example/x)">x</span>',
        ),
        '<span>x</span>',
      );
      expect(
        sanitizeBodyHtml(
          '<span style="background-image: URL(https://evil.example/x)">x</span>',
        ),
        '<span>x</span>',
      );
      expect(
        sanitizeBodyHtml('<span style="width: expression (alert(1))">x</span>'),
        '<span>x</span>',
      );
      expect(
        sanitizeBodyHtml(
          '<span style="behavior: url (https://evil.example/x)">x</span>',
        ),
        '<span>x</span>',
      );
      expect(
        sanitizeBodyHtml('<span style="color: red">x</span>'),
        '<span style="color: red;">x</span>',
      );
    });

    test(
      'sanitizeBodyHtml structurally rejects css escapes and obfuscation',
      () {
        expect(
          sanitizeBodyHtml(
            '<span style="color: \\75rl(https://evil.example/x)">x</span>',
          ),
          '<span>x</span>',
        );
        expect(
          sanitizeBodyHtml(
            '<span style="color: u\\72l(https://evil.example/x)">x</span>',
          ),
          '<span>x</span>',
        );
        expect(
          sanitizeBodyHtml(
            '<span style="color: url/**/(https://evil.example/x)">x</span>',
          ),
          '<span>x</span>',
        );
        expect(
          sanitizeBodyHtml(
            '<span style="color: url\\28 https://evil.example/x)">x</span>',
          ),
          '<span>x</span>',
        );
        expect(
          sanitizeBodyHtml(
            '<span style="color: exp/**/ression(alert(1))">x</span>',
          ),
          '<span>x</span>',
        );
        expect(
          sanitizeBodyHtml(
            '<span style="color: \\65 xpression(alert(1))">x</span>',
          ),
          '<span>x</span>',
        );
        expect(
          sanitizeBodyHtml(
            '<span style="-moz-binding: url(https://evil.example/x)">x</span>',
          ),
          '<span>x</span>',
        );
        expect(
          sanitizeBodyHtml(
            '<span style="background:url(data:text/html,x)">x</span>',
          ),
          '<span>x</span>',
        );
        expect(
          sanitizeBodyHtml('<span style="color: red">x</span>'),
          '<span style="color: red;">x</span>',
        );
        expect(
          sanitizeBodyHtml('<span style="font-size: 14pt">x</span>'),
          '<span style="font-size: 14pt;">x</span>',
        );
        expect(
          sanitizeBodyHtml(
            '''<span style='font-family: "Segoe UI"'>x</span>''',
          ),
          '<span style="font-family: &quot;Segoe UI&quot;;">x</span>',
        );
        expect(
          sanitizeBodyHtml(
            '<span style="color: red; background-image: url(x)">x</span>',
          ),
          '<span style="color: red;">x</span>',
        );
      },
    );

    test('bodyWasEdited compares across html and plain text', () {
      expect(bodyWasEdited(null, ''), isFalse);
      expect(bodyWasEdited('<p>Hello</p>', 'Hello'), isFalse);
      expect(bodyWasEdited('<p>Hello</p>', 'Hello  '), isFalse);
      expect(bodyWasEdited('Hello', 'Hello!'), isTrue);
      expect(bodyWasEdited('a\n\nb', 'a b'), isFalse);
    });
  });
}
