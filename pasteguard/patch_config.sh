#!/bin/sh
# Patch the YAML file
python3 -c "
import yaml
p = '/app/presidio_analyzer/conf/default.yaml'
with open(p) as f: cfg = yaml.safe_load(f)
ignore = cfg['ner_model_configuration']['labels_to_ignore']
for l in ['DATE', 'FAC', 'NORP', 'TIME']:
    if l not in ignore: ignore.append(l)
with open(p, 'w') as f:
    yaml.dump(cfg, f, default_flow_style=False, allow_unicode=True, sort_keys=False)
"
echo "Patched labels_to_ignore"

# Now execute the original CMD (supervisord)
exec "$@"