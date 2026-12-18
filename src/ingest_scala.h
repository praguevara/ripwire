#pragma once

#if !defined( RIPWIRE_INGEST_TU )
#error "ingest_scala.h is a section of ingest.cpp; include it only there"
#endif

// ingest_scala.h — Scala's (.scala) receiver reader for the shared capture path, and its indentation prescan. The language is
// chosen by its LangFacts columns (infixMemberCalls in ingest_binds.h memberOnlyReceiver; defScopeWalker Scala, whose walker
// scalaEnclosingScopeOf sits beside Kotlin's in ingest_names.h because the two share one owner climb). Nothing here resolves a
// name: it only says what a call is written on, and whether a file is indented past what the vendored scanner can carry.

namespace rw
{
namespace
{

// Scala: the receiver a call's callee is written on, given the callee name's parent. `recv.f( x )` and `recv.f[ T ]( x )` hold the
// name as the `field:` of a field_expression, whose `value:` is the receiver; `recv f x` holds it as the `operator:` of an
// infix_expression, whose `left:` is the receiver. Null for a bare `f( x )` / `f[ T ]( x )`, which stays an implicit-this call.
inline TSNode scalaMemberReceiver( TSNode parent ) noexcept
{
    const char* t     = ts_node_type( parent );
    const bool  infix = kindIs( t, "infix_expression" );
    return infix || kindIs( t, "field_expression" ) ? fieldChild( parent, infix ? NodeField::Left : NodeField::Value ) : TSNode{};
}

// The Scala indentation prescan (ingest_prewarm.h refuseNesting; the ceiling and the measurement behind it are at
// kMaxScalaIndentDepth in ingest.h). The mirror is a stack of leading-blank widths: a line indented deeper than the stack's top
// pushes its width, and a shallower line pops every entry wider than itself — the regions an indentation-syntax file can hold open
// at once, each width counted the way the scanner counts it (one per space or tab). Every non-blank line counts: inside a comment
// or a multi-line string too, and in a brace-syntax file, where the scanner opens no region at all. An over-count refuses a file
// that would have parsed, and the --skipped row says so; it never admits one that would not. One O( n ) pass, no allocation.
// NOT mirrored, a stated floor: the regions the scanner opens without a deeper line (a same-line colon lambda, a same-width case
// region). Several hundred of those nested inside one another reach the same reset with this scan passing.
struct ScalaLine
{
    std::uint32_t width = 0;       // leading spaces and tabs, one each
    bool          blank = false;   // nothing else on the line
};
// The line starting at `at`, which is moved to the start of the next one.
inline ScalaLine scalaNextLine( std::string_view bytes, std::size_t& at ) noexcept
{
    const std::size_t first = bytes.find_first_not_of( " \t", at );
    const std::size_t stop  = first == std::string_view::npos ? bytes.size() : first;
    const ScalaLine   line{ static_cast<std::uint32_t>( std::min<std::size_t>( stop - at, UINT32_MAX ) ),
                            stop == bytes.size() || bytes[ stop ] == '\n' || bytes[ stop ] == '\r' };
    const std::size_t eol = bytes.find( '\n', stop );
    at = eol == std::string_view::npos ? bytes.size() : eol + 1;
    return line;
}
inline bool scalaIndentTooDeep( std::string_view bytes ) noexcept
{
    std::array<std::uint32_t, kMaxScalaIndentDepth> open {};
    std::size_t                                     depth = 0;
    for( std::size_t at = 0; at < bytes.size(); )
    {
        const ScalaLine line = scalaNextLine( bytes, at );
        if( line.blank )
        {
            continue;
        }
        while( depth > 0 && open[ depth - 1 ] > line.width )
        {
            --depth;
        }
        if( depth > 0 && open[ depth - 1 ] == line.width )
        {
            continue;   // the region this line continues
        }
        if( depth == open.size() )
        {
            return true;
        }
        open[ depth++ ] = line.width;
    }
    return false;
}

}   // namespace
}   // namespace rw
