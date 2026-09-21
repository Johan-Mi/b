tokens: std.MultiArrayList(Token),
index: usize = 0,
cst: Cst.Builder,
oomed: bool = false,

pub fn parse(
    source: [*]const u8,
    tokens: std.MultiArrayList(Token),
    arena: std.mem.Allocator,
) !Cst {
    var p: Parser = .{ .tokens = tokens, .cst = .init(source, arena) };
    p.cst.startNode(.document) catch {
        p.oomed = true;
    };
    while (!p.at(.eof))
        p.parseTopLevelItem();
    p.cst.finishNode();
    return if (p.oomed) error.OutOfMemory else p.cst.finish();
}

fn parseTopLevelItem(p: *Parser) void {
    if (!p.at(.identifier))
        p.@"error"()
    else switch (p.peekNth(1)) {
        .@"(" => p.parseFunction(),
        .@";", .@"{", .@"[" => p.parseGlobalDeclaration(),
        else => p.@"error"(),
    }
}

fn parseGlobalDeclaration(p: *Parser) void {
    std.debug.assert(p.at(.identifier));
    p.startNode(.global_declaration);

    p.bump();

    if (p.at(.@"[")) {
        p.startNode(.vector_size);

        p.bump();

        if (!p.eat(.@"]")) {
            p.parseExpression();
            _ = p.eat(.@"]");
        }

        p.cst.finishNode();
    }

    if (p.at(.@"{")) {
        p.startNode(.vector_initializer);

        p.bump();

        while (!p.at(.eof) and !p.eat(.@"}")) {
            switch (p.peek()) {
                .@";" => break,
                .@"," => p.bump(),
                else => p.parseExpression(),
            }
        }

        p.cst.finishNode();
    }

    _ = p.eat(.@";");

    p.cst.finishNode();
}

fn parseFunction(p: *Parser) void {
    std.debug.assert(p.at(.identifier));
    p.startNode(.function);

    p.bump();
    p.parseFunctionParameters();
    p.parseStatement();

    p.cst.finishNode();
}

fn parseFunctionParameters(p: *Parser) void {
    std.debug.assert(p.at(.@"("));
    p.startNode(.function_parameters);

    p.bump();
    while (!p.at(.eof) and !p.eat(.@")"))
        p.@"error"();

    p.cst.finishNode();
}

fn parseStatement(p: *Parser) void {
    switch (p.peek()) {
        .@";" => p.parseNullStatement(),
        .@"{" => p.parseCompoundStatement(),
        .kw_auto => p.parseAuto(),
        .kw_extrn => p.parseExtrn(),
        .kw_if => p.parseIf(),
        .kw_while => p.parseWhile(),
        else => p.parseExpressionStatement(),
    }
}

fn parseNullStatement(p: *Parser) void {
    std.debug.assert(p.at(.@";"));
    p.startNode(.null_statement);

    p.bump();

    p.cst.finishNode();
}

fn parseCompoundStatement(p: *Parser) void {
    std.debug.assert(p.at(.@"{"));
    p.startNode(.compound_statement);

    p.bump();
    while (!p.at(.eof) and !p.eat(.@"}"))
        p.parseStatement();

    p.cst.finishNode();
}

fn parseAuto(p: *Parser) void {
    std.debug.assert(p.at(.kw_auto));
    p.startNode(.auto);

    p.bump();
    while (true) {
        switch (p.peek()) {
            .identifier, .@"," => p.bump(),
            .@";" => {
                p.bump();
                break;
            },
            else => break,
        }
    }

    p.cst.finishNode();
}

fn parseExtrn(p: *Parser) void {
    std.debug.assert(p.at(.kw_extrn));
    p.startNode(.extrn);

    p.bump();
    while (true) {
        switch (p.peek()) {
            .identifier, .@"," => p.bump(),
            .@";" => {
                p.bump();
                break;
            },
            else => break,
        }
    }

    p.cst.finishNode();
}

fn parseIf(p: *Parser) void {
    std.debug.assert(p.at(.kw_if));
    p.startNode(.@"if");

    p.bump();
    _ = p.eat(.@"(");
    p.parseExpression();
    _ = p.eat(.@")");
    p.parseStatement();

    p.cst.finishNode();
}

fn parseWhile(p: *Parser) void {
    std.debug.assert(p.at(.kw_while));
    p.startNode(.@"while");

    p.bump();
    _ = p.eat(.@"(");
    p.parseExpression();
    _ = p.eat(.@")");
    p.parseStatement();

    p.cst.finishNode();
}

fn parseExpressionStatement(p: *Parser) void {
    p.startNode(.expression_statement);

    p.parseExpression();
    _ = p.eat(.@";");

    p.cst.finishNode();
}

fn parseExpression(p: *Parser) void {
    p.parseExpressionRecursively(0);
}

fn parseAtom(p: *Parser) void {
    switch (p.peek()) {
        .identifier => if (p.peekNth(1) == .@"(")
            p.parseFunctionCall()
        else
            p.parseVariable(),
        .number, .string_literal, .character_literal, .bcd_literal => {
            p.bump();
        },
        .@"(" => p.parseParenthesizedExpression(),
        else => p.@"error"(),
    }
}

fn parseVariable(p: *Parser) void {
    std.debug.assert(p.at(.identifier));
    p.startNode(.variable);

    p.bump();

    p.cst.finishNode();
}

fn parseParenthesizedExpression(p: *Parser) void {
    std.debug.assert(p.at(.@"("));
    p.startNode(.parenthesized_expression);

    p.bump();
    p.parseExpression();
    _ = p.eat(.@")");

    p.cst.finishNode();
}

fn parseFunctionCall(p: *Parser) void {
    std.debug.assert(p.at(.identifier));
    p.startNode(.function_call);

    p.bump();

    std.debug.assert(p.at(.@"("));
    p.startNode(.arguments);

    p.bump();
    while (!p.at(.eof) and !p.eat(.@")")) {
        switch (p.peek()) {
            .@"," => p.bump(),
            else => p.parseExpression(),
        }
    }

    p.cst.finishNode();
    p.cst.finishNode();
}

fn parseExpressionRecursively(p: *Parser, bp_min: BindingPower) void {
    const checkpoint = p.makeCheckpoint();

    if (prefixBindingPower(p.peek())) |bp_right| {
        p.startNode(.prefix_operation);
        p.bump();
        p.parseExpressionRecursively(bp_right);
        p.cst.finishNode();
    } else p.parseAtom();

    while (true) {
        const op = p.peek();
        if (postfixBindingPower(op)) |bp_left| {
            if (bp_left < bp_min) break;

            p.bump();
            if (op == .@"[") {
                p.parseExpression();
                _ = p.eat(.@"]");
            }

            p.cst.finishNodeAt(checkpoint, .postfix_operation) catch {
                p.oomed = true;
            };
        } else if (infixBindingPower(op)) |bp| {
            if (bp.left < bp_min) break;

            p.bump();
            if (op == .@"?") {
                p.parseExpression();
                _ = p.eat(.@":");
            }
            p.startNode(.rhs);
            p.parseExpressionRecursively(bp.right);
            p.cst.finishNode();

            p.cst.finishNodeAt(checkpoint, .infix_operation) catch {
                p.oomed = true;
            };
        } else {
            break;
        }
    }
}

const BindingPower = u5;

pub fn prefixBindingPower(kind: SyntaxKind) ?BindingPower {
    return switch (kind) {
        .@"#", .@"##", .@"~", .@"-", .@"#-", .@"!", .@"*", .@"&", .@"++", .@"--", .@"@" => 23,
        else => null,
    };
}

pub fn postfixBindingPower(kind: SyntaxKind) ?BindingPower {
    return switch (kind) {
        .@"++", .@"--" => 23,
        .@"[" => 25,
        else => null,
    };
}

pub fn infixBindingPower(kind: SyntaxKind) ?struct { left: BindingPower, right: BindingPower } {
    return switch (kind) {
        .@"=",
        .@"*=",
        .@"/=",
        .@"%=",
        .@"+=",
        .@"-=",
        .@"<<=",
        .@">>=",
        .@"&=",
        .@"^=",
        .@"|=",
        => .{ .left = 2, .right = 1 },
        .@"?" => .{ .left = 4, .right = 3 },
        .@"||" => .{ .left = 5, .right = 6 },
        .@"&&" => .{ .left = 7, .right = 8 },
        .@"==",
        .@"!=",
        .@"<",
        .@"<=",
        .@">",
        .@">=",
        .@"#==",
        .@"#!=",
        .@"#<",
        .@"#<=",
        .@"#>",
        .@"#>=",
        => .{ .left = 9, .right = 10 },
        .@"+",
        .@"-",
        .@"#+",
        .@"#-",
        => .{ .left = 11, .right = 12 },
        .@"*",
        .@"/",
        .@"%",
        .@"#*",
        .@"#/",
        => .{ .left = 13, .right = 14 },
        .@"|" => .{ .left = 15, .right = 16 },
        .@"^" => .{ .left = 17, .right = 18 },
        .@"&" => .{ .left = 19, .right = 20 },
        .@"<<",
        .@">>",
        => .{ .left = 21, .right = 22 },
        else => null,
    };
}

fn @"error"(p: *Parser) void {
    p.startNode(.@"error");
    p.parseAnything();
    p.cst.finishNode();
}

fn parseAnything(p: *Parser) void {
    switch (p.peek()) {
        .@"(" => {
            p.bump();
            while (!p.at(.eof) and !p.eat(.@")"))
                p.parseAnything();
        },
        .@"{" => {
            p.bump();
            while (!p.at(.eof) and !p.eat(.@"}"))
                p.parseAnything();
        },
        .@"[" => {
            p.bump();
            while (!p.at(.eof) and !p.eat(.@"]"))
                p.parseAnything();
        },
        .@";" => p.parseNullStatement(),
        .kw_auto => p.parseAuto(),
        .kw_extrn => p.parseExtrn(),
        .kw_if => p.parseIf(),
        .kw_while => p.parseWhile(),
        else => p.bump(),
    }
}

fn bump(p: *Parser) void {
    while (!p.at(.eof)) {
        const token = p.tokens.get(p.index);
        p.cst.token(token.kind, token.source.len) catch {
            p.oomed = true;
        };
        p.index += 1;
        if (token.kind != .trivia) break;
    }
}

fn startNode(p: *Parser, kind: SyntaxKind) void {
    p.skipTrivia();
    p.cst.startNode(kind) catch {
        p.oomed = true;
    };
}

fn makeCheckpoint(p: *Parser) Cst.Builder.Checkpoint {
    p.skipTrivia();
    return p.cst.makeCheckpoint();
}

fn skipTrivia(p: *Parser) void {
    while (p.index < p.tokens.len) : (p.index += 1) {
        const token = p.tokens.get(p.index);
        if (token.kind != .trivia) break;
        p.cst.token(token.kind, token.source.len) catch {
            p.oomed = true;
        };
    }
}

fn eat(p: *Parser, kind: SyntaxKind) bool {
    if (p.at(kind)) {
        p.bump();
        return true;
    } else return false;
}

fn at(p: *Parser, kind: SyntaxKind) bool {
    return p.peek() == kind;
}

fn peek(p: Parser) SyntaxKind {
    const kinds = p.tokens.items(.kind);
    const index = std.mem.indexOfNonePos(SyntaxKind, kinds, p.index, &.{.trivia}) orelse return .eof;
    return kinds[index];
}

fn peekNth(p: Parser, n: usize) SyntaxKind {
    var i: usize = 0;
    return for (p.tokens.items(.kind)[p.index..]) |kind| {
        if (kind == .trivia) continue;
        if (i == n) break kind;
        i += 1;
    } else .eof;
}

test "fuzz parser" {
    try std.testing.fuzz({}, fuzzParser, .{});
}

fn fuzzParser(_: void, smith: *std.testing.Smith) !void {
    var buffer: [1024]u8 = undefined;
    const input_bytes = buffer[0..smith.slice(&buffer)];
    var lexer: @import("Lexer.zig") = .init(input_bytes);
    var tokens: std.MultiArrayList(Token) = .empty;
    defer tokens.deinit(std.testing.allocator);

    while (lexer.next()) |token| {
        try tokens.append(std.testing.allocator, token);
    }

    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();

    _ = try parse(input_bytes.ptr, tokens, arena.allocator());
}

const Parser = @This();

const Cst = @import("Cst.zig");
const std = @import("std");
const SyntaxKind = @import("syntax.zig").Kind;
const Token = @import("Lexer.zig").Token;
