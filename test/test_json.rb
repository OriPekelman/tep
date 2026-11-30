require_relative "helper"
require "json"

# SpinelKit::Json -- pure-Ruby JSON encode primitives + flat-key decode.
class TestJson < TepTest
  app_source <<~RB
    require 'sinatra'

    # ---- encode side ----
    get '/escape' do
      res.headers["Content-Type"] = "application/json"
      SpinelKit::Json.quote("a\\"b\\nc")
    end

    get '/object' do
      res.headers["Content-Type"] = "application/json"
      "{" + SpinelKit::Json.encode_pair_str("name", "alice") + "," +
            SpinelKit::Json.encode_pair_int("age", 30) + "}"
    end

    get '/array' do
      res.headers["Content-Type"] = "application/json"
      SpinelKit::Json.from_str_array(["a", "b", "c"])
    end

    get '/int_array' do
      res.headers["Content-Type"] = "application/json"
      SpinelKit::Json.from_int_array([1, 2, 3])
    end

    get '/echo_html' do
      res.headers["Content-Type"] = "application/json"
      "{" + SpinelKit::Json.encode_pair_str("payload", "<script>alert(1)</script>") + "}"
    end

    # ---- decode side ----
    post '/parse_str' do
      res.headers["Content-Type"] = "text/plain"
      SpinelKit::Json.get_str(req.raw_body, "name")
    end

    post '/parse_int' do
      res.headers["Content-Type"] = "text/plain"
      SpinelKit::Json.get_int(req.raw_body, "n").to_s
    end

    post '/has_key' do
      res.headers["Content-Type"] = "text/plain"
      SpinelKit::Json.has_key?(req.raw_body, "x") ? "yes" : "no"
    end

    post '/skip_nested' do
      # Read a top-level key past a nested object (skip_value should
      # walk the nested object correctly).
      res.headers["Content-Type"] = "text/plain"
      SpinelKit::Json.get_str(req.raw_body, "after")
    end

    post '/parse_float' do
      res.headers["Content-Type"] = "text/plain"
      SpinelKit::Json.get_float(req.raw_body, "x").to_s
    end
  RB

  def test_quote_escapes
    res = get("/escape")
    # The route quoted the string `a"b\nc`; the escape should turn
    # the quote and newline into \" and \n. The HTTP body is JSON,
    # so the client sees: "a\"b\nc"
    assert_match(/"a\\"b\\nc"/, res.body)
  end

  def test_encode_pair_str_and_int
    res = get("/object")
    assert_equal '{"name":"alice","age":30}', res.body.strip
  end

  def test_from_str_array
    res = get("/array")
    assert_equal '["a","b","c"]', res.body.strip
  end

  def test_from_int_array
    res = get("/int_array")
    assert_equal "[1,2,3]", res.body.strip
  end

  def test_html_chars_are_escaped_in_strings
    # JSON escape includes backslash + quote; tag chars (< > /) pass
    # through as-is (legal JSON, the client does its own HTML escape
    # if it embeds the value).
    res = get("/echo_html")
    assert_match(/"payload":"<script>alert\(1\)<\\\/script>"|"payload":"<script>alert\(1\)<\/script>"/, res.body)
  end

  BS_U = 92.chr + "u"

  def test_get_str
    res = post("/parse_str", '{"name":"alice","age":30}')
    assert_equal "alice", res.body.strip
  end

  def test_get_str_missing_returns_empty
    res = post("/parse_str", '{"other":"value"}')
    assert_equal "", res.body.strip
  end

  def test_get_int
    res = post("/parse_int", '{"n":42}')
    assert_equal "42", res.body.strip
  end

  def test_get_int_negative
    res = post("/parse_int", '{"n":-7}')
    assert_equal "-7", res.body.strip
  end

  def test_has_key
    res = post("/has_key", '{"x":1}')
    assert_equal "yes", res.body.strip
    res = post("/has_key", '{"y":1}')
    assert_equal "no", res.body.strip
  end

  def test_skips_nested_objects
    body = '{"first":{"a":1,"b":{"c":2}},"after":"target"}'
    res = post("/skip_nested", body)
    assert_equal "target", res.body.strip
  end

  def test_skips_strings_with_braces
    # The skip-string walker should ignore { / } inside string values.
    body = '{"first":"has{}braces","after":"target"}'
    res = post("/skip_nested", body)
    assert_equal "target", res.body.strip
  end

  def test_handles_escaped_quote_in_string
    # \" inside a value-string must not terminate the string and
    # corrupt the walk.
    body = '{"first":"has \\"quote\\" inside","after":"target"}'
    res = post("/skip_nested", body)
    assert_equal "target", res.body.strip
  end

  def test_get_float_decimal
    res = post("/parse_float", '{"x":3.14}')
    assert_equal "3.14", res.body.strip
  end

  def test_get_float_negative
    res = post("/parse_float", '{"x":-0.5}')
    assert_equal "-0.5", res.body.strip
  end

  def test_get_float_integer_literal
    # JSON integer 42 read as float -> 42.0
    res = post("/parse_float", '{"x":42}')
    assert_equal "42.0", res.body.strip
  end

  def test_get_float_exponent
    res = post("/parse_float", '{"x":1.5e2}')
    assert_equal "150.0", res.body.strip
  end

  def test_get_float_missing_key_returns_zero
    res = post("/parse_float", '{"other":42}')
    assert_equal "0.0", res.body.strip
  end

  # ---- \uXXXX escapes decode to UTF-8 ----
  # Clients that escape non-ASCII (Python's json.dumps by default) send
  # these.

  def test_get_str_decodes_unicode_escapes
    ["été", "日本語", "€ 5", "mixed é 日 x"].each do |text|
      doc = JSON.generate({ "name" => text }, ascii_only: true)
      assert_includes doc, BS_U
      res = post("/parse_str", doc)
      assert_equal text, res.body.dup.force_encoding("UTF-8").strip
    end
  end

  def test_get_str_decodes_escaped_ascii
    res = post("/parse_str", '{"name":"' + BS_U + '0041' + BS_U + '002fb"}')
    assert_equal "A/b", res.body.strip
  end

  def test_get_str_decodes_surrogate_pairs
    text = "ok 😀 𝄞 done"
    doc = JSON.generate({ "name" => text }, ascii_only: true)
    res = post("/parse_str", doc)
    assert_equal text, res.body.dup.force_encoding("UTF-8").strip
  end

  def test_get_str_lone_surrogate_is_replacement_character
    res = post("/parse_str", '{"name":"a' + BS_U + 'd83db"}')
    assert_equal "a" + [0xFFFD].pack("U") + "b", res.body.dup.force_encoding("UTF-8").strip
  end

  def test_get_str_malformed_unicode_escape_does_not_crash
    res = post("/parse_str", '{"name":"a' + BS_U + 'zz"}')
    assert_equal "a?zz", res.body.strip
  end

  def test_value_after_unicode_escape_is_still_found
    doc = JSON.generate({ "nest" => "é😀", "after" => "next" }, ascii_only: true)
    res = post("/skip_nested", doc)
    assert_equal "next", res.body.strip
  end
end
