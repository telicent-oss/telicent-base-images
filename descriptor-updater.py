"""Update pinned UBI bases without crossing image repositories or major versions."""
import argparse
import json
import re
from pathlib import Path
from urllib.request import urlopen

FROM = re.compile(r'^(from:\s*")([^"\s]+)("\s*)$', re.MULTILINE)
HUB_IMAGE = re.compile(r'redhat/ubi(9|10)-minimal')
REDHAT_IMAGE = re.compile(r'registry\.access\.redhat\.com/ubi(9|10)/ubi-minimal')


def tag_key(tag, major):
    """Accept timestamp aliases and versioned release tags, excluding sources/digests."""
    match = re.fullmatch(r'(?:(\d+)\.(\d+)-)?(\d+)', tag)
    if not match:
        return None
    version_major, minor, timestamp = match.groups()
    if version_major is not None and int(version_major) != major:
        return None
    # Timestamp aliases and full release tags identify the same build.
    return int(timestamp)


def get_tags(image):
    """Read all tag pages from the registry that owns this descriptor's base."""
    if HUB_IMAGE.fullmatch(image):
        url = f'https://hub.docker.com/v2/repositories/{image}/tags?page_size=100'
    else:
        repository = image.split('/', 1)[1]
        url = f'https://registry.access.redhat.com/v2/{repository}/tags/list'
    tags = []
    while url:
        with urlopen(url, timeout=60) as response:
            data = json.load(response)
        if 'results' in data:
            tags.extend(item['name'] for item in data['results'])
        else:
            tags.extend(data.get('tags', []))
        url = data.get('next')
    return tags


def update_image_version(file_path, fetch_tags=get_tags):
    path = Path(file_path)
    content = path.read_text()
    match = FROM.search(content)
    if not match:
        return False
    image, current_tag = match[2].rsplit(':', 1)
    supported = HUB_IMAGE.fullmatch(image) or REDHAT_IMAGE.fullmatch(image)
    if not supported:
        return False
    major = int(supported[1])
    current = tag_key(current_tag, major)
    if current is None:
        raise ValueError(f'{path}: unsupported current UBI tag {current_tag}')
    candidates = [(tag_key(tag, major), tag) for tag in fetch_tags(image)]
    candidates = [(key, tag) for key, tag in candidates if key is not None]
    if not candidates:
        raise ValueError(f'{image}: no supported release tags found')
    latest_key, latest_tag = max(candidates)
    if latest_key <= current:
        print(f'{path}: already current ({current_tag})')
        return False
    replacement = f'{match[1]}{image}:{latest_tag}{match[3]}'
    path.write_text(content[:match.start()] + replacement + content[match.end():])
    print(f'{path}: {current_tag} -> {latest_tag}')
    return True


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('directory', nargs='?', type=Path,
                        default=Path(__file__).resolve().parent / 'image-descriptors')
    args = parser.parse_args()
    cache = {}

    def cached_tags(image):
        if image not in cache:
            cache[image] = get_tags(image)
        return cache[image]

    for path in sorted(args.directory.glob('*.yaml')):
        update_image_version(path, cached_tags)


if __name__ == '__main__':
    main()
