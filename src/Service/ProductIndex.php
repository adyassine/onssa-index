<?php

namespace App\Service;

/**
 * Loads the ONSSA phytosanitary product index from data/products.json and
 * provides filtering, faceting and pagination over it.
 */
final class ProductIndex
{
    /** Columns offered as free-text filters (high cardinality). */
    public const TEXT_FILTERS = [
        'matiere_active' => 'Matière active',
        'produit' => 'Produit',
        'fournisseur' => 'Fournisseur',
        'numero_homologation' => 'Numéro homologation',
        'usage' => 'Usage',
        'culture' => 'Culture',
        'dose' => 'Dose',
    ];

    /** Columns offered as drop-down (select) filters (low cardinality). */
    public const CHOICE_FILTERS = [
        'detenteur' => 'Détenteur',
        'categorie' => 'Catégorie',
        'formulation' => 'Formulation',
        'tableau_toxicologique' => 'Tableau toxicologique',
    ];

    /** Fields scanned by the global keyword search box. */
    private const KEYWORD_FIELDS = [
        'produit', 'matiere_active', 'detenteur', 'fournisseur',
        'numero_homologation', 'categorie', 'usage', 'culture',
    ];

    /** @var array<int,array<string,string>>|null */
    private ?array $rows = null;

    public function __construct(private readonly string $dataFile)
    {
    }

    /**
     * @param array<string,string|null> $filters keyed by column name, plus optional
     *                                            'q' (keyword) and 'valid_only' ('1')
     * @return array{rows: array<int,array<string,string>>, total: int, page: int, pages: int, perPage: int}
     */
    public function search(array $filters, int $page = 1, int $perPage = 50): array
    {
        // Tokenise the keyword query: every word must appear somewhere in the
        // row's searchable text (order-independent, whitespace-tolerant).
        $tokens = preg_split('/\s+/', mb_strtolower(trim((string) ($filters['q'] ?? ''))), -1, \PREG_SPLIT_NO_EMPTY) ?: [];
        $validOnly = ($filters['valid_only'] ?? '') === '1';
        $today = new \DateTimeImmutable('today');

        $matches = [];
        foreach ($this->all() as $row) {
            if ($tokens) {
                $haystack = '';
                foreach (self::KEYWORD_FIELDS as $f) {
                    $haystack .= ' '.($row[$f] ?? '');
                }
                $haystack = mb_strtolower($haystack);
                foreach ($tokens as $token) {
                    if (!str_contains($haystack, $token)) {
                        continue 2;
                    }
                }
            }

            foreach (self::TEXT_FILTERS as $field => $_) {
                $needle = trim((string) ($filters[$field] ?? ''));
                if ('' !== $needle && !str_contains(mb_strtolower($row[$field] ?? ''), mb_strtolower($needle))) {
                    continue 2;
                }
            }

            foreach (self::CHOICE_FILTERS as $field => $_) {
                $want = (string) ($filters[$field] ?? '');
                if ('' !== $want && ($row[$field] ?? '') !== $want) {
                    continue 2;
                }
            }

            if ($validOnly) {
                $exp = $this->parseDate($row['valable_jusquau'] ?? '');
                if (null === $exp || $exp < $today) {
                    continue;
                }
            }

            $matches[] = $row;
        }

        $total = \count($matches);
        $pages = max(1, (int) ceil($total / $perPage));
        $page = max(1, min($page, $pages));
        $slice = \array_slice($matches, ($page - 1) * $perPage, $perPage);

        return [
            'rows' => $slice,
            'total' => $total,
            'page' => $page,
            'pages' => $pages,
            'perPage' => $perPage,
        ];
    }

    /**
     * Distinct sorted values for a column (used to build select/datalist options).
     *
     * @return string[]
     */
    public function distinct(string $field): array
    {
        $values = [];
        foreach ($this->all() as $row) {
            $v = trim((string) ($row[$field] ?? ''));
            if ('' !== $v) {
                $values[$v] = true;
            }
        }
        $keys = array_keys($values);
        sort($keys, \SORT_NATURAL | \SORT_FLAG_CASE);

        return $keys;
    }

    public function count(): int
    {
        return \count($this->all());
    }

    /** @return array<int,array<string,string>> */
    private function all(): array
    {
        if (null === $this->rows) {
            $json = file_get_contents($this->dataFile);
            if (false === $json) {
                throw new \RuntimeException(sprintf('Cannot read data file "%s".', $this->dataFile));
            }
            /** @var array<int,array<string,string>> $decoded */
            $decoded = json_decode($json, true, 512, \JSON_THROW_ON_ERROR);
            $this->rows = $decoded;
        }

        return $this->rows;
    }

    private function parseDate(string $value): ?\DateTimeImmutable
    {
        $value = trim($value);
        if ('' === $value) {
            return null;
        }
        $d = \DateTimeImmutable::createFromFormat('!d/m/Y', $value);

        return $d ?: null;
    }
}
