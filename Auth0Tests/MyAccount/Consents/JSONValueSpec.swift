import Foundation
import Quick
import Nimble

@testable import Auth0

class JSONValueSpec: QuickSpec {

    override class func spec() {

        let decoder = JSONDecoder()

        func decode(_ json: String) throws -> JSONValue {
            return try decoder.decode(JSONValue.self, from: Data(json.utf8))
        }

        describe("decoding") {

            it("should decode a string") {
                expect(try decode("\"hello\"")) == .string("hello")
            }

            it("should decode true and false as bool") {
                expect(try decode("true")) == .bool(true)
                expect(try decode("false")) == .bool(false)
            }

            it("should decode 1 and 0 as numbers, not bool") {
                expect(try decode("1")) == .number(1)
                expect(try decode("0")) == .number(0)
            }

            it("should decode a fractional number") {
                expect(try decode("1.5")) == .number(1.5)
            }

            it("should decode null") {
                expect(try decode("null")) == .null
            }

            it("should decode an array") {
                expect(try decode("[1, true, \"a\", null]")) == .array([.number(1), .bool(true), .string("a"), .null])
            }

            it("should decode nested objects") {
                let value = try decode("{\"a\":{\"b\":[1,{\"c\":false}]},\"d\":\"x\"}")
                let expected: JSONValue = .object([
                    "a": .object(["b": .array([.number(1), .object(["c": .bool(false)])])]),
                    "d": .string("x")
                ])
                expect(value) == expected
            }

        }

        describe("encoding") {

            it("should round trip every case") {
                let original: JSONValue = .object([
                    "string": .string("s"),
                    "number": .number(1),
                    "fraction": .number(1.5),
                    "true": .bool(true),
                    "false": .bool(false),
                    "null": .null,
                    "array": .array([.number(0), .bool(true), .null, .object(["k": .string("v")])]),
                    "object": .object(["nested": .array([])])
                ])
                let data = try JSONEncoder().encode(original)
                expect(try decoder.decode(JSONValue.self, from: data)) == original
            }

        }

    }

}
