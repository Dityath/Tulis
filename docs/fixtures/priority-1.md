# Priority 1 manual QA fixture

Save this as `priority-1.md` before testing image paths and asset import. The image file `sample.png` is intentionally not included: create it during QA beside this Markdown file. No binary fixture is required in the repository.

## Reveal, selection, and formatting

Select **bold words**, *italic words*, and `inline code`; also select this heading and run the paragraph/heading commands. Keep the surrounding prose to verify edits preserve it.

## Lists

- First bullet
- Second bullet
  - Nested child
    - Grandchild
  - Second child
- Third bullet

1. First ordered item
2. Second ordered item
3. Third ordered item

- [ ] Unchecked task
- [x] Checked task

## Fenced code and language aliases

```swift
struct Note {
    let title = "hello"
    // comment
}
```

```js
const answer = 42;
// JavaScript alias
```

```ts
type Note = { title: string };
```

```json
{"ok": true, "count": 3}
```

```py
def greet(name):
    return "hello " + name
```

```sh
echo "hello"
```

```unknown-language
This should remain readable as plain code.
```

```
An unlabelled block should remain readable as plain code.
```

## Image

Create `sample.png` beside this fixture for the relative image display check:

![Local sample](sample.png)

## Table

| Name | Notes | Count |
| :--- | :---: | ---: |
| Ada | first row | 1 |
| Lin | second row | 2 |

## Find, brackets, and surrounding text

Search for `second row`, replace it, then undo. Type paired characters here: **bold**, (parentheses), [brackets], and "quotes".

Keep this sentence before a table or image when testing local edits. Keep this sentence after it as well, and verify both survive each edit.
