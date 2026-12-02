# `json.loads`が返す値の型。
#
# `json.loads`の戻り値は`Any`なので、そのまま使うと何を取り出しても型検査が通ってしまう。
# この型で受ければ、`isinstance`で絞った先の要素の型まで決まる。
type JsonValue = (
    None | bool | int | float | str | list[JsonValue] | dict[str, JsonValue]
)
