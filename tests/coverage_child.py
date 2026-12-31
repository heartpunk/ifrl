"""Run only in a child interpreter to check subprocess coverage in Bazel."""


def choice(value):
    if value:
        return 1
    return 0


assert (choice(True), choice(False)) == (1, 0)
